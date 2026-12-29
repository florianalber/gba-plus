package require ::quartus::project
package require ::quartus::flow

if {[info exists ::env(K3V_PROJECT_ROOT)] && [file isdirectory $::env(K3V_PROJECT_ROOT)]} {
    set base_dir [file normalize $::env(K3V_PROJECT_ROOT)]
} else {
    set base_dir [file normalize [pwd]]
}

project_open -revision ap_core src/fpga/build/gba_pocket.qpf
set_global_assignment -name NUM_PARALLEL_PROCESSORS 4

# Optional experiment hooks (used by the sweep workflow, never by release builds):
#   K3V_SEED=<n>                         fitter seed
#   K3V_QSF_OVERRIDES="NAME=VALUE;..."   global assignments replacing the QSF values
if {[info exists ::env(K3V_SEED)] && $::env(K3V_SEED) ne ""} {
    post_message "Experiment: SEED = $::env(K3V_SEED)"
    set_global_assignment -name SEED $::env(K3V_SEED)
}
if {[info exists ::env(K3V_QSF_OVERRIDES)] && $::env(K3V_QSF_OVERRIDES) ne ""} {
    foreach pair [split $::env(K3V_QSF_OVERRIDES) ";"] {
        set pair [string trim $pair]
        if {$pair eq ""} { continue }
        set eq [string first "=" $pair]
        if {$eq < 1} { error "bad K3V_QSF_OVERRIDES entry: $pair" }
        set name [string trim [string range $pair 0 [expr {$eq - 1}]]]
        set value [string trim [string range $pair [expr {$eq + 1}] end]]
        post_message "Experiment: $name = $value"
        set_global_assignment -name $name $value
    }
}

export_assignments
project_close

# The tools are started one by one instead of with "execute_flow -compile": that gave one of two
# netlists for the same source and seed (37,766 or 37,717 logic cells, about one run in three
# the second), so a seed that met timing in one build missed it in the next. Started like this,
# synthesis gave the same netlist every time. Why the flow command differs is not known.
cd [file join $base_dir src fpga build]
foreach step {
    {quartus_sh -t ../apf/build_id_gen.tcl}
    {quartus_map gba_pocket -c ap_core --parallel=4}
    {quartus_fit gba_pocket -c ap_core --parallel=4}
    {quartus_asm gba_pocket -c ap_core}
    {quartus_sta gba_pocket -c ap_core}
} {
    post_message "Running: $step"
    if {[catch {exec {*}$step >@stdout 2>@stderr} result]} {
        post_message -type error "Failed: $step: $result"
        exit 1
    }
}
cd $base_dir

# Run custom STA report for detailed timing path analysis.
file mkdir [file join $base_dir build_output reports]
post_message "Running custom STA report..."
if {[catch {qexec "quartus_sta -t scripts/sta_custom_report.tcl"} result]} {
    post_message -type warning "Custom STA report failed: $result"
} else {
    post_message "Custom STA completed successfully."
}

# Verify reports were generated
foreach f {build_output/reports/ap_core.sta.paths_setup.rpt
           build_output/reports/ap_core.sta.paths_hold.rpt
           build_output/reports/ap_core.sta.clock_summary.rpt} {
    if {[file exists $f]} {
        post_message "Report OK: $f"
    } else {
        post_message -type warning "Report MISSING: $f"
    }
}
