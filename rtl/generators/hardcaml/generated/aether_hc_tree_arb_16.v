module aether_hc_tree_arb_16 (
    req,
    gnt_valid,
    gnt_idx,
    gnt_onehot
);

    input [15:0] req;
    output gnt_valid;
    output [3:0] gnt_idx;
    output [15:0] gnt_onehot;

    wire _103;
    wire _102;
    wire _101;
    wire _100;
    wire _99;
    wire _98;
    wire _97;
    wire _95;
    wire _96;
    wire _93;
    wire _94;
    wire _91;
    wire _92;
    wire _89;
    wire _90;
    wire _86;
    wire _87;
    wire _88;
    wire _83;
    wire _84;
    wire _85;
    wire _79;
    wire _80;
    wire _81;
    wire _82;
    wire _75;
    wire _76;
    wire _77;
    wire _78;
    wire _71;
    wire _70;
    wire _72;
    wire _69;
    wire _73;
    wire _68;
    wire _74;
    wire [15:0] _104;
    wire [15:0] _36;
    wire [15:0] _105;
    wire [3:0] _63;
    wire [3:0] _62;
    wire [3:0] _64;
    wire [3:0] _60;
    wire [3:0] _59;
    wire [3:0] _61;
    wire [3:0] _65;
    wire [3:0] _56;
    wire [3:0] _55;
    wire [3:0] _57;
    wire [3:0] _53;
    wire [3:0] _52;
    wire [3:0] _54;
    wire [3:0] _58;
    wire [3:0] _66;
    wire [3:0] _48;
    wire [3:0] _47;
    wire [3:0] _49;
    wire [3:0] _45;
    wire [3:0] _44;
    wire [3:0] _46;
    wire [3:0] _50;
    wire [3:0] _41;
    wire [3:0] _40;
    wire [3:0] _42;
    wire [3:0] _38;
    wire [3:0] _37;
    wire [3:0] _39;
    wire [3:0] _43;
    wire [3:0] _51;
    wire [3:0] _67;
    wire _31;
    wire _30;
    wire _32;
    wire _28;
    wire _27;
    wire _29;
    wire _33;
    wire _24;
    wire _23;
    wire _25;
    wire _21;
    wire _20;
    wire _22;
    wire _26;
    wire _34;
    wire _16;
    wire _15;
    wire _17;
    wire _13;
    wire _12;
    wire _14;
    wire _18;
    wire _9;
    wire _8;
    wire _10;
    wire _6;
    wire _5;
    wire _7;
    wire _11;
    wire _19;
    wire _35;
    assign _103 = _95 & _93;
    assign _102 = _95 & _91;
    assign _101 = _95 & _89;
    assign _100 = _95 & _87;
    assign _99 = _95 & _84;
    assign _98 = _95 & _81;
    assign _97 = _95 & _77;
    assign _95 = ~ _68;
    assign _96 = _95 & _73;
    assign _93 = _86 & _83;
    assign _94 = _68 & _93;
    assign _91 = _86 & _80;
    assign _92 = _68 & _91;
    assign _89 = _86 & _76;
    assign _90 = _68 & _89;
    assign _86 = ~ _69;
    assign _87 = _86 & _72;
    assign _88 = _68 & _87;
    assign _83 = _79 & _75;
    assign _84 = _69 & _83;
    assign _85 = _68 & _84;
    assign _79 = ~ _70;
    assign _80 = _79 & _71;
    assign _81 = _69 & _80;
    assign _82 = _68 & _81;
    assign _75 = ~ _71;
    assign _76 = _70 & _75;
    assign _77 = _69 & _76;
    assign _78 = _68 & _77;
    assign _71 = _67[0:0];
    assign _70 = _67[1:1];
    assign _72 = _70 & _71;
    assign _69 = _67[2:2];
    assign _73 = _69 & _72;
    assign _68 = _67[3:3];
    assign _74 = _68 & _73;
    assign _104 = { _74,
                    _78,
                    _82,
                    _85,
                    _88,
                    _90,
                    _92,
                    _94,
                    _96,
                    _97,
                    _98,
                    _99,
                    _100,
                    _101,
                    _102,
                    _103 };
    assign _36 = 16'b0000000000000000;
    assign _105 = _35 ? _104 : _36;
    assign _63 = 4'b0000;
    assign _62 = 4'b0001;
    assign _64 = _5 ? _63 : _62;
    assign _60 = 4'b0010;
    assign _59 = 4'b0011;
    assign _61 = _8 ? _60 : _59;
    assign _65 = _7 ? _64 : _61;
    assign _56 = 4'b0100;
    assign _55 = 4'b0101;
    assign _57 = _12 ? _56 : _55;
    assign _53 = 4'b0110;
    assign _52 = 4'b0111;
    assign _54 = _15 ? _53 : _52;
    assign _58 = _14 ? _57 : _54;
    assign _66 = _11 ? _65 : _58;
    assign _48 = 4'b1000;
    assign _47 = 4'b1001;
    assign _49 = _20 ? _48 : _47;
    assign _45 = 4'b1010;
    assign _44 = 4'b1011;
    assign _46 = _23 ? _45 : _44;
    assign _50 = _22 ? _49 : _46;
    assign _41 = 4'b1100;
    assign _40 = 4'b1101;
    assign _42 = _27 ? _41 : _40;
    assign _38 = 4'b1110;
    assign _37 = 4'b1111;
    assign _39 = _30 ? _38 : _37;
    assign _43 = _29 ? _42 : _39;
    assign _51 = _26 ? _50 : _43;
    assign _67 = _19 ? _66 : _51;
    assign _31 = req[15:15];
    assign _30 = req[14:14];
    assign _32 = _30 | _31;
    assign _28 = req[13:13];
    assign _27 = req[12:12];
    assign _29 = _27 | _28;
    assign _33 = _29 | _32;
    assign _24 = req[11:11];
    assign _23 = req[10:10];
    assign _25 = _23 | _24;
    assign _21 = req[9:9];
    assign _20 = req[8:8];
    assign _22 = _20 | _21;
    assign _26 = _22 | _25;
    assign _34 = _26 | _33;
    assign _16 = req[7:7];
    assign _15 = req[6:6];
    assign _17 = _15 | _16;
    assign _13 = req[5:5];
    assign _12 = req[4:4];
    assign _14 = _12 | _13;
    assign _18 = _14 | _17;
    assign _9 = req[3:3];
    assign _8 = req[2:2];
    assign _10 = _8 | _9;
    assign _6 = req[1:1];
    assign _5 = req[0:0];
    assign _7 = _5 | _6;
    assign _11 = _7 | _10;
    assign _19 = _11 | _18;
    assign _35 = _19 | _34;
    assign gnt_valid = _35;
    assign gnt_idx = _67;
    assign gnt_onehot = _105;

endmodule
