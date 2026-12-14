module aether_hc_tree_arb_8 (
    req,
    gnt_valid,
    gnt_idx,
    gnt_onehot
);

    input [7:0] req;
    output gnt_valid;
    output [2:0] gnt_idx;
    output [7:0] gnt_onehot;

    wire _53;
    wire _52;
    wire _51;
    wire _49;
    wire _50;
    wire _47;
    wire _48;
    wire _44;
    wire _45;
    wire _46;
    wire _41;
    wire _42;
    wire _43;
    wire _38;
    wire _37;
    wire _39;
    wire _36;
    wire _40;
    wire [7:0] _54;
    wire [7:0] _20;
    wire [7:0] _55;
    wire [2:0] _32;
    wire [2:0] _31;
    wire [2:0] _33;
    wire [2:0] _29;
    wire [2:0] _28;
    wire [2:0] _30;
    wire [2:0] _34;
    wire [2:0] _25;
    wire [2:0] _24;
    wire [2:0] _26;
    wire [2:0] _22;
    wire [2:0] _21;
    wire [2:0] _23;
    wire [2:0] _27;
    wire [2:0] _35;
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
    assign _53 = _49 & _47;
    assign _52 = _49 & _45;
    assign _51 = _49 & _42;
    assign _49 = ~ _36;
    assign _50 = _49 & _39;
    assign _47 = _44 & _41;
    assign _48 = _36 & _47;
    assign _44 = ~ _37;
    assign _45 = _44 & _38;
    assign _46 = _36 & _45;
    assign _41 = ~ _38;
    assign _42 = _37 & _41;
    assign _43 = _36 & _42;
    assign _38 = _35[0:0];
    assign _37 = _35[1:1];
    assign _39 = _37 & _38;
    assign _36 = _35[2:2];
    assign _40 = _36 & _39;
    assign _54 = { _40,
                   _43,
                   _46,
                   _48,
                   _50,
                   _51,
                   _52,
                   _53 };
    assign _20 = 8'b00000000;
    assign _55 = _19 ? _54 : _20;
    assign _32 = 3'b000;
    assign _31 = 3'b001;
    assign _33 = _5 ? _32 : _31;
    assign _29 = 3'b010;
    assign _28 = 3'b011;
    assign _30 = _8 ? _29 : _28;
    assign _34 = _7 ? _33 : _30;
    assign _25 = 3'b100;
    assign _24 = 3'b101;
    assign _26 = _12 ? _25 : _24;
    assign _22 = 3'b110;
    assign _21 = 3'b111;
    assign _23 = _15 ? _22 : _21;
    assign _27 = _14 ? _26 : _23;
    assign _35 = _11 ? _34 : _27;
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
    assign gnt_valid = _19;
    assign gnt_idx = _35;
    assign gnt_onehot = _55;

endmodule
