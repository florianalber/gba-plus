#!/usr/bin/env python3
"""Generates screen_overlay_rom.sv: 5x7 and 3x5 font (ASCII 0x20-0x5F), cartridges, fill colours,
and the small drawings of the game picture (indicator icons, signature).
Usage: gen.py <out.sv>"""
import sys
F = {
' ':"00000 00000 00000 00000 00000 00000 00000",'!':"00100 00100 00100 00100 00100 00000 00100",
'"':"01010 01010 00000 00000 00000 00000 00000",'#':"01010 11111 01010 01010 01010 11111 01010",
'$':"00100 01111 10100 01110 00101 11110 00100",'%':"11001 11010 00010 00100 01000 01011 10011",
'&':"01100 10010 10100 01000 10101 10010 01101","'":"00100 00100 00000 00000 00000 00000 00000",
'(':"00010 00100 01000 01000 01000 00100 00010",')':"01000 00100 00010 00010 00010 00100 01000",
'*':"00000 00100 10101 01110 10101 00100 00000",'+':"00000 00100 00100 11111 00100 00100 00000",
',':"00000 00000 00000 00000 00110 00100 01000",'-':"00000 00000 00000 11111 00000 00000 00000",
'.':"00000 00000 00000 00000 00000 00110 00110",'/':"00001 00001 00010 00100 01000 10000 10000",
'0':"01110 10001 10011 10101 11001 10001 01110",'1':"00100 01100 00100 00100 00100 00100 01110",
'2':"01110 10001 00001 00010 00100 01000 11111",'3':"11110 00001 00001 01110 00001 00001 11110",
'4':"00010 00110 01010 10010 11111 00010 00010",'5':"11111 10000 11110 00001 00001 10001 01110",
'6':"00110 01000 10000 11110 10001 10001 01110",'7':"11111 00001 00010 00100 01000 01000 01000",
'8':"01110 10001 10001 01110 10001 10001 01110",'9':"01110 10001 10001 01111 00001 00010 01100",
':':"00000 00110 00110 00000 00110 00110 00000",';':"00000 00110 00110 00000 00110 00100 01000",
'<':"00010 00100 01000 10000 01000 00100 00010",'=':"00000 00000 11111 00000 11111 00000 00000",
'>':"01000 00100 00010 00001 00010 00100 01000",'?':"01110 10001 00001 00010 00100 00000 00100",
'@':"01110 10001 10111 10101 10111 10000 01110",
'A':"01110 10001 10001 11111 10001 10001 10001",'B':"11110 10001 10001 11110 10001 10001 11110",
'C':"01110 10001 10000 10000 10000 10001 01110",'D':"11110 10001 10001 10001 10001 10001 11110",
'E':"11111 10000 10000 11110 10000 10000 11111",'F':"11111 10000 10000 11110 10000 10000 10000",
'G':"01110 10001 10000 10111 10001 10001 01111",'H':"10001 10001 10001 11111 10001 10001 10001",
'I':"01110 00100 00100 00100 00100 00100 01110",'J':"00111 00010 00010 00010 00010 10010 01100",
'K':"10001 10010 10100 11000 10100 10010 10001",'L':"10000 10000 10000 10000 10000 10000 11111",
'M':"10001 11011 10101 10101 10001 10001 10001",'N':"10001 11001 10101 10011 10001 10001 10001",
'O':"01110 10001 10001 10001 10001 10001 01110",'P':"11110 10001 10001 11110 10000 10000 10000",
'Q':"01110 10001 10001 10001 10101 10010 01101",'R':"11110 10001 10001 11110 10100 10010 10001",
'S':"01111 10000 10000 01110 00001 00001 11110",'T':"11111 00100 00100 00100 00100 00100 00100",
'U':"10001 10001 10001 10001 10001 10001 01110",'V':"10001 10001 10001 10001 10001 01010 00100",
'W':"10001 10001 10001 10101 10101 10101 01010",'X':"10001 10001 01010 00100 01010 10001 10001",
'Y':"10001 10001 01010 00100 00100 00100 00100",'Z':"11111 00001 00010 00100 01000 10000 11111",
'[':"01110 01000 01000 01000 01000 01000 01110",'\\':"10000 10000 01000 00100 00010 00001 00001",
']':"01110 00010 00010 00010 00010 00010 01110",'^':"00100 01010 10001 00000 00000 00000 00000",
'_':"00000 00000 00000 00000 00000 00000 11111",
}
assert len(F) == 64, len(F)
def lerp(a,b,t): return tuple(int(a[i]+(b[i]-a[i])*t) for i in range(3))
PAL_UNUSED = {"GBC":[(24,120,160),(32,176,168),(96,216,144),(192,240,120),(255,248,176)],
       "GBA":[(64,64,232),(112,72,240),(200,96,232),(255,128,176),(255,200,140)]}
def grad(p,u):
    u*=len(p)-1; i=min(int(u),len(p)-2); return lerp(p[i],p[i+1],u-i)
TRI=["1000","1100","1110","1111","1110","1100","1000"]
# Drawings are rows of 0 (nothing), 1 (first colour) and 2 (second colour).
def tris(k,hollow=False,step=4):
    w=step*(k-1)+4; rows=[[0]*w for _ in range(7)]
    for y in range(7):
        for j in range(k):
            for x in range(4):
                if TRI[y][x]=='1': rows[y][j*step+x]=1
    if hollow:      # the inside is the second colour: the overlay fills it or leaves it dark
        src=[r[:] for r in rows]
        for y in range(1,6):
            for x in range(1,w-1):
                if src[y][x] and src[y][x+1] and src[y-1][x] and src[y+1][x] and src[y][x-1]: rows[y][x]=2
    return rows
def glyph(c,v):     # a letter of the 5x7 font
    return [[v if b=='1' else 0 for b in r] for r in F[c].split()]
def beside(*parts): # drawings next to each other, one empty column between them
    out=[[] for _ in range(7)]
    for i,p in enumerate(parts):
        for y in range(7): out[y]+=([0] if i else [])+p[y]
    return out
LOCK=[[2 if c=='o' else 0 for c in r] for r in (".ooo.","o...o","o...o","ooooo","oo.oo","oo.oo","ooooo")]
# 1 = 2x, 2 = 3x, 3 = 0.5x, 4 = rewind, 5 = a macro plays, 6 = speed or rewind is blocked
ICONS={1:tris(2),2:tris(3),3:tris(1,True),4:[r[::-1] for r in tris(2)],
       5:beside(tris(1),glyph('M',2)),6:beside(tris(1),LOCK)}
BW=14  # box: 14 x 9 incl. 1 px shadow, icon right aligned
def shadowed(bm,ox,bw):
    """The drawing with one pixel of shadow around it, in a box bw wide and 9 high:
    0 clear, 1 shadow, 2 first colour, 3 second colour."""
    w=len(bm[0]); out=[]
    for y in range(9):
        row=[]
        for x in range(bw):
            iy,ix=y-1,x-ox
            on=bm[iy][ix] if 0<=iy<7 and 0<=ix<w else 0
            near=any(0<=iy+dy<7 and 0<=ix+dx<w and bm[iy+dy][ix+dx] for dy in(-1,0,1) for dx in(-1,0,1))
            row.append(on+1 if on else (1 if near else 0))
        out.append(row)
    return out
def icon_rows(bm): return shadowed(bm,BW-1-len(bm[0]),BW)
# signature at the start of a game: the core's short name, its "+" in the second colour
SIGNS={"gbc":"GBC+","gba":"GBA+","gb":"GB+"}
def sign_rows(name):
    bm=beside(*[glyph(c,2 if c=='+' else 1) for c in name])
    return shadowed(bm,1,len(bm[0])+2)
o=[]
o.append("// Generated by tools/gen_screen_overlay_rom.py, do not edit.\n// SPDX-License-Identifier: GPL-3.0-or-later\n`default_nettype none\n")
o.append("// 5x7 font, ASCII 0x20..0x5F at index c-0x20. Bit 4 is the leftmost column.\n// An initialised array with a registered read, so it goes into a block RAM, not logic.\nmodule overlay_font (\n    input  wire       clk,\n    input  wire [5:0] ch,\n    input  wire [2:0] row,\n    output reg  [4:0] bits = 0\n);\n  (* romstyle = \"M10K\" *) reg [4:0] rom [0:511];\n  integer i;\n  initial begin\n    for (i = 0; i < 512; i = i + 1) rom[i] = 5'b00000;")
for i in range(64):
    rows=F[chr(0x20+i)].split()
    for r in range(7):
        if rows[r]!="00000": o.append(f"    rom[{i*8+r}] = 5'b{rows[r]};")
o.append("  end\n  always @(posedge clk) bits <= rom[{ch, row}];\nendmodule\n")
# 3x5 font for the percentage, "SAVE > SD" and the credit line; ASCII 0x20..0x5F, missing = blank
S = {
' ':"000 000 000 000 000",'%':"101 001 010 100 101",'-':"000 000 111 000 000",'.':"000 000 000 000 010",
'>':"100 010 001 010 100",'_':"000 000 000 000 111",'/':"001 001 010 100 100",':':"000 010 000 010 000",
'0':"111 101 101 101 111",'1':"010 110 010 010 111",'2':"111 001 111 100 111",'3':"111 001 111 001 111",
'4':"101 101 111 001 001",'5':"111 100 111 001 111",'6':"111 100 111 101 111",'7':"111 001 001 001 001",
'8':"111 101 111 101 111",'9':"111 101 111 001 111",
'A':"010 101 111 101 101",'B':"110 101 110 101 110",'C':"011 100 100 100 011",'D':"110 101 101 101 110",
'E':"111 100 110 100 111",'F':"111 100 110 100 100",'G':"011 100 101 101 011",'H':"101 101 111 101 101",
'I':"111 010 010 010 111",'J':"001 001 001 101 010",'K':"101 101 110 101 101",'L':"100 100 100 100 111",
'M':"101 111 111 101 101",'N':"110 101 101 101 101",'O':"010 101 101 101 010",'P':"110 101 110 100 100",
'Q':"010 101 101 110 011",'R':"110 101 110 101 101",'S':"011 100 010 001 110",'T':"111 010 010 010 010",
'U':"101 101 101 101 111",'V':"101 101 101 101 010",'W':"101 101 111 111 101",'X':"101 101 010 101 101",
'Y':"101 101 010 010 010",'Z':"111 001 010 100 111",
}
o.append("// 3x5 font, ASCII 0x20..0x5F at index c-0x20. Bit 2 is the leftmost column. Block RAM.\nmodule overlay_font_small (\n    input  wire       clk,\n    input  wire [5:0] ch,\n    input  wire [2:0] row,\n    output reg  [2:0] bits = 0\n);\n  (* romstyle = \"M10K\" *) reg [2:0] rom [0:511];\n  integer i;\n  initial begin\n    for (i = 0; i < 512; i = i + 1) rom[i] = 3'b000;")
for i in range(64):
    c=chr(0x20+i)
    if c not in S: continue
    rows=S[c].split()
    for r in range(5):
        if rows[r]!="000": o.append(f"    rom[{i*8+r}] = 3'b{rows[r]};")
o.append("  end\n  always @(posedge clk) bits <= rom[{ch, row}];\nendmodule\n")

# cartridge silhouettes: class per pixel
# 0 outside, 1 outline, 2 body, 3 label edge, 4 grip ridge (GB) / contact (GBA)
def cart(gba):
    if gba:
        W,H=44,30
        def inside(x,y):
            if not (0<=x<W and 0<=y<H): return False
            if y<4 and (x<6 or x>W-7): return False
            if y<6 and (x<3 or x>W-4): return False
            if x in (0,W-1) and y in (6,H-1): return False
            return True
        lab=(8,8,W-9,H-7)
    else:
        W,H=32,36
        def inside(x,y):
            if not (0<=x<W and 0<=y<H): return False
            if x+(H-y)>W+H-6 and y<6: return False
            if (x,y) in ((0,0),(0,H-1),(W-1,H-1)): return False
            return True
        lab=(5,9,W-6,H-8)
    cls={}
    for y in range(H):
        for x in range(W):
            if not inside(x,y): continue
            edge=not(inside(x-1,y) and inside(x+1,y) and inside(x,y-1) and inside(x,y+1))
            c=1 if edge else 2
            lx0,ly0,lx1,ly1=lab
            if c==2 and lx0<=x<=lx1 and ly0<=y<=ly1 and (x in (lx0,lx1) or y in (ly0,ly1)): c=3
            if c==2 and not gba and 1<=y<=4 and x%3==1 and 4<x<W-8: c=4
            if c==2 and gba and y>=H-3 and x%3==0 and 9<x<W-10: c=4
            if c: cls[(x,y)]=c
    return W,H,cls
for name,gba in (("gbc",False),("gba",True)):
    W,H,cls=cart(gba)
    cb=6 if gba else 5
    o.append(f"// Cartridge silhouette {W}x{H}: 0 outside, 1 outline, 2 body, 3 label edge, 4 {'contact' if gba else 'grip ridge'}.\n// Address {{row, column}}, column {cb} bits. Block RAM.\nmodule overlay_cart_{name} (\n    input  wire        clk,\n    input  wire [10:0] addr,\n    output reg  [2:0]  cls = 0\n);\n  (* romstyle = \"M10K\" *) reg [2:0] rom [0:2047];\n  integer i;\n  initial begin\n    for (i = 0; i < 2048; i = i + 1) rom[i] = 3'd0;")
    for (x,y),c in sorted(cls.items(), key=lambda t:(t[0][1],t[0][0])):
        o.append(f"    rom[{(y<<cb)|x}] = 3'd{c};")
    o.append("  end\n  always @(posedge clk) cls <= rom[addr];\nendmodule\n")

# fill colours from the top of the cartridge (light) to the bottom (deep), 64 steps
FILL={"gbc":((144,240,200),(32,168,152)),"gba":((176,128,255),(88,64,216))}
for name,(hi,lo) in FILL.items():
    o.append(f"// Fill colour by height, 64 steps from the top (light) to the bottom, 5:5:5 RGB. Block RAM.\nmodule overlay_fill_{name} (\n    input  wire       clk,\n    input  wire [5:0] pos,\n    output reg [14:0] rgb = 0\n);\n  (* romstyle = \"M10K\" *) reg [14:0] rom [0:63];\n  initial begin")
    for i in range(64):
        c=lerp(hi,lo,i/63); v=(c[0]>>3)<<10|(c[1]>>3)<<5|(c[2]>>3)
        o.append(f"    rom[{i}] = 15'h{v:04X};")
    o.append("  end\n  always @(posedge clk) rgb <= rom[pos];\nendmodule\n")

# Small drawings of the game picture in one block RAM per core: 2 bits per pixel
# (0 clear, 1 shadow, 2 first colour, 3 second colour).
#   address 0sss rrrr cccc: indicator icon s (1..6), row r (0..8), column c (0..13)
#   address 100r rrrc cccc: signature, row r (0..8), column c
for name,text in SIGNS.items():
    sr=sign_rows(text)
    o.append(f"// Indicator icons ({BW} x 9) and the signature \"{text}\" ({len(sr[0])} x 9), 2 bits per pixel:\n// 0 clear, 1 shadow, 2 first colour, 3 second colour. Address {{0, icon, row, column}} or\n// {{3'b100, row, column}} for the signature. Block RAM.\nmodule overlay_glyph_{name} (\n    input  wire        clk,\n    input  wire [11:0] addr,\n    output reg  [1:0]  cls = 0\n);\n  (* romstyle = \"M10K\" *) reg [1:0] rom [0:4095];\n  integer i;\n  initial begin\n    for (i = 0; i < 4096; i = i + 1) rom[i] = 2'd0;")
    for st,bm in ICONS.items():
        for y,row in enumerate(icon_rows(bm)):
            for x,c in enumerate(row):
                if c: o.append(f"    rom[{(st<<8)|(y<<4)|x}] = 2'd{c};")
    for y,row in enumerate(sr):
        for x,c in enumerate(row):
            if c: o.append(f"    rom[{0x800|(y<<5)|x}] = 2'd{c};")
    o.append("  end\n  always @(posedge clk) cls <= rom[addr];\nendmodule\n")
o.append("`default_nettype wire\n")
open(sys.argv[1],"w").write("\n".join(o))
