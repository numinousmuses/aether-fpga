module aether_hc_dep_wakeup_16 (
    rst_n,
    clk,
    sub_dep_mask,
    done_id,
    done_valid,
    sub_slot,
    sub_valid,
    ready_vec
);

    input rst_n;
    input clk;
    input [15:0] sub_dep_mask;
    input [3:0] done_id;
    input done_valid;
    input [3:0] sub_slot;
    input sub_valid;
    output [15:0] ready_vec;

    wire [15:0] _247;
    wire [15:0] _104;
    wire [15:0] _105;
    wire _64;
    wire [15:0] _106;
    reg [15:0] _111;
    wire [15:0] _1;
    wire _248;
    wire [15:0] _113;
    wire [15:0] _114;
    wire _112;
    wire [15:0] _115;
    reg [15:0] _118;
    wire [15:0] _2;
    wire _246;
    wire [15:0] _120;
    wire [15:0] _121;
    wire _119;
    wire [15:0] _122;
    reg [15:0] _125;
    wire [15:0] _3;
    wire _244;
    wire [15:0] _127;
    wire [15:0] _128;
    wire _126;
    wire [15:0] _129;
    reg [15:0] _132;
    wire [15:0] _4;
    wire _242;
    wire [15:0] _134;
    wire [15:0] _135;
    wire _133;
    wire [15:0] _136;
    reg [15:0] _139;
    wire [15:0] _5;
    wire _240;
    wire [15:0] _141;
    wire [15:0] _142;
    wire _140;
    wire [15:0] _143;
    reg [15:0] _146;
    wire [15:0] _6;
    wire _238;
    wire [15:0] _148;
    wire [15:0] _149;
    wire _147;
    wire [15:0] _150;
    reg [15:0] _153;
    wire [15:0] _7;
    wire _236;
    wire [15:0] _155;
    wire [15:0] _156;
    wire _154;
    wire [15:0] _157;
    reg [15:0] _160;
    wire [15:0] _8;
    wire _234;
    wire [15:0] _162;
    wire [15:0] _163;
    wire _161;
    wire [15:0] _164;
    reg [15:0] _167;
    wire [15:0] _9;
    wire _232;
    wire [15:0] _169;
    wire [15:0] _170;
    wire _168;
    wire [15:0] _171;
    reg [15:0] _174;
    wire [15:0] _10;
    wire _230;
    wire [15:0] _176;
    wire [15:0] _177;
    wire _175;
    wire [15:0] _178;
    reg [15:0] _181;
    wire [15:0] _11;
    wire _228;
    wire [15:0] _183;
    wire [15:0] _184;
    wire _182;
    wire [15:0] _185;
    reg [15:0] _188;
    wire [15:0] _12;
    wire _226;
    wire [15:0] _190;
    wire [15:0] _191;
    wire _189;
    wire [15:0] _192;
    reg [15:0] _195;
    wire [15:0] _13;
    wire _224;
    wire [15:0] _197;
    wire [15:0] _198;
    wire _196;
    wire [15:0] _199;
    reg [15:0] _202;
    wire [15:0] _14;
    wire _222;
    wire [15:0] _204;
    wire [15:0] _205;
    wire _203;
    wire [15:0] _206;
    reg [15:0] _209;
    wire [15:0] _15;
    wire _220;
    wire vdd;
    wire _108;
    wire _101;
    wire _100;
    wire _99;
    wire _98;
    wire _97;
    wire _96;
    wire _95;
    wire _93;
    wire _94;
    wire _91;
    wire _92;
    wire _89;
    wire _90;
    wire _87;
    wire _88;
    wire _84;
    wire _85;
    wire _86;
    wire _81;
    wire _82;
    wire _83;
    wire _77;
    wire _78;
    wire _79;
    wire _80;
    wire _73;
    wire _74;
    wire _75;
    wire _76;
    wire _69;
    wire _68;
    wire _70;
    wire _67;
    wire _71;
    wire _66;
    wire _72;
    wire [15:0] _102;
    wire [15:0] _103;
    wire [15:0] _211;
    wire [15:0] _212;
    wire _61;
    wire _60;
    wire _59;
    wire _58;
    wire _57;
    wire _56;
    wire _55;
    wire _53;
    wire _54;
    wire _51;
    wire _52;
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
    wire _37;
    wire _38;
    wire _39;
    wire _40;
    wire _33;
    wire _34;
    wire _35;
    wire _36;
    wire _29;
    wire _28;
    wire _30;
    wire _27;
    wire _31;
    wire _26;
    wire _32;
    wire [15:0] _62;
    wire [15:0] _63;
    wire _210;
    wire [15:0] _213;
    reg [15:0] _216;
    wire [15:0] _23;
    wire _218;
    wire [15:0] _249;
    assign _247 = 16'b0000000000000000;
    assign _104 = ~ _103;
    assign _105 = _1 & _104;
    assign _64 = _63[0:0];
    assign _106 = _64 ? sub_dep_mask : _105;
    always @(posedge clk) begin
        if (_108)
            _111 <= _247;
        else
            _111 <= _106;
    end
    assign _1 = _111;
    assign _248 = _1 == _247;
    assign _113 = ~ _103;
    assign _114 = _2 & _113;
    assign _112 = _63[1:1];
    assign _115 = _112 ? sub_dep_mask : _114;
    always @(posedge clk) begin
        if (_108)
            _118 <= _247;
        else
            _118 <= _115;
    end
    assign _2 = _118;
    assign _246 = _2 == _247;
    assign _120 = ~ _103;
    assign _121 = _3 & _120;
    assign _119 = _63[2:2];
    assign _122 = _119 ? sub_dep_mask : _121;
    always @(posedge clk) begin
        if (_108)
            _125 <= _247;
        else
            _125 <= _122;
    end
    assign _3 = _125;
    assign _244 = _3 == _247;
    assign _127 = ~ _103;
    assign _128 = _4 & _127;
    assign _126 = _63[3:3];
    assign _129 = _126 ? sub_dep_mask : _128;
    always @(posedge clk) begin
        if (_108)
            _132 <= _247;
        else
            _132 <= _129;
    end
    assign _4 = _132;
    assign _242 = _4 == _247;
    assign _134 = ~ _103;
    assign _135 = _5 & _134;
    assign _133 = _63[4:4];
    assign _136 = _133 ? sub_dep_mask : _135;
    always @(posedge clk) begin
        if (_108)
            _139 <= _247;
        else
            _139 <= _136;
    end
    assign _5 = _139;
    assign _240 = _5 == _247;
    assign _141 = ~ _103;
    assign _142 = _6 & _141;
    assign _140 = _63[5:5];
    assign _143 = _140 ? sub_dep_mask : _142;
    always @(posedge clk) begin
        if (_108)
            _146 <= _247;
        else
            _146 <= _143;
    end
    assign _6 = _146;
    assign _238 = _6 == _247;
    assign _148 = ~ _103;
    assign _149 = _7 & _148;
    assign _147 = _63[6:6];
    assign _150 = _147 ? sub_dep_mask : _149;
    always @(posedge clk) begin
        if (_108)
            _153 <= _247;
        else
            _153 <= _150;
    end
    assign _7 = _153;
    assign _236 = _7 == _247;
    assign _155 = ~ _103;
    assign _156 = _8 & _155;
    assign _154 = _63[7:7];
    assign _157 = _154 ? sub_dep_mask : _156;
    always @(posedge clk) begin
        if (_108)
            _160 <= _247;
        else
            _160 <= _157;
    end
    assign _8 = _160;
    assign _234 = _8 == _247;
    assign _162 = ~ _103;
    assign _163 = _9 & _162;
    assign _161 = _63[8:8];
    assign _164 = _161 ? sub_dep_mask : _163;
    always @(posedge clk) begin
        if (_108)
            _167 <= _247;
        else
            _167 <= _164;
    end
    assign _9 = _167;
    assign _232 = _9 == _247;
    assign _169 = ~ _103;
    assign _170 = _10 & _169;
    assign _168 = _63[9:9];
    assign _171 = _168 ? sub_dep_mask : _170;
    always @(posedge clk) begin
        if (_108)
            _174 <= _247;
        else
            _174 <= _171;
    end
    assign _10 = _174;
    assign _230 = _10 == _247;
    assign _176 = ~ _103;
    assign _177 = _11 & _176;
    assign _175 = _63[10:10];
    assign _178 = _175 ? sub_dep_mask : _177;
    always @(posedge clk) begin
        if (_108)
            _181 <= _247;
        else
            _181 <= _178;
    end
    assign _11 = _181;
    assign _228 = _11 == _247;
    assign _183 = ~ _103;
    assign _184 = _12 & _183;
    assign _182 = _63[11:11];
    assign _185 = _182 ? sub_dep_mask : _184;
    always @(posedge clk) begin
        if (_108)
            _188 <= _247;
        else
            _188 <= _185;
    end
    assign _12 = _188;
    assign _226 = _12 == _247;
    assign _190 = ~ _103;
    assign _191 = _13 & _190;
    assign _189 = _63[12:12];
    assign _192 = _189 ? sub_dep_mask : _191;
    always @(posedge clk) begin
        if (_108)
            _195 <= _247;
        else
            _195 <= _192;
    end
    assign _13 = _195;
    assign _224 = _13 == _247;
    assign _197 = ~ _103;
    assign _198 = _14 & _197;
    assign _196 = _63[13:13];
    assign _199 = _196 ? sub_dep_mask : _198;
    always @(posedge clk) begin
        if (_108)
            _202 <= _247;
        else
            _202 <= _199;
    end
    assign _14 = _202;
    assign _222 = _14 == _247;
    assign _204 = ~ _103;
    assign _205 = _15 & _204;
    assign _203 = _63[14:14];
    assign _206 = _203 ? sub_dep_mask : _205;
    always @(posedge clk) begin
        if (_108)
            _209 <= _247;
        else
            _209 <= _206;
    end
    assign _15 = _209;
    assign _220 = _15 == _247;
    assign vdd = 1'b1;
    assign _108 = ~ rst_n;
    assign _101 = _93 & _91;
    assign _100 = _93 & _89;
    assign _99 = _93 & _87;
    assign _98 = _93 & _85;
    assign _97 = _93 & _82;
    assign _96 = _93 & _79;
    assign _95 = _93 & _75;
    assign _93 = ~ _66;
    assign _94 = _93 & _71;
    assign _91 = _84 & _81;
    assign _92 = _66 & _91;
    assign _89 = _84 & _78;
    assign _90 = _66 & _89;
    assign _87 = _84 & _74;
    assign _88 = _66 & _87;
    assign _84 = ~ _67;
    assign _85 = _84 & _70;
    assign _86 = _66 & _85;
    assign _81 = _77 & _73;
    assign _82 = _67 & _81;
    assign _83 = _66 & _82;
    assign _77 = ~ _68;
    assign _78 = _77 & _69;
    assign _79 = _67 & _78;
    assign _80 = _66 & _79;
    assign _73 = ~ _69;
    assign _74 = _68 & _73;
    assign _75 = _67 & _74;
    assign _76 = _66 & _75;
    assign _69 = done_id[0:0];
    assign _68 = done_id[1:1];
    assign _70 = _68 & _69;
    assign _67 = done_id[2:2];
    assign _71 = _67 & _70;
    assign _66 = done_id[3:3];
    assign _72 = _66 & _71;
    assign _102 = { _72,
                    _76,
                    _80,
                    _83,
                    _86,
                    _88,
                    _90,
                    _92,
                    _94,
                    _95,
                    _96,
                    _97,
                    _98,
                    _99,
                    _100,
                    _101 };
    assign _103 = done_valid ? _102 : _247;
    assign _211 = ~ _103;
    assign _212 = _23 & _211;
    assign _61 = _53 & _51;
    assign _60 = _53 & _49;
    assign _59 = _53 & _47;
    assign _58 = _53 & _45;
    assign _57 = _53 & _42;
    assign _56 = _53 & _39;
    assign _55 = _53 & _35;
    assign _53 = ~ _26;
    assign _54 = _53 & _31;
    assign _51 = _44 & _41;
    assign _52 = _26 & _51;
    assign _49 = _44 & _38;
    assign _50 = _26 & _49;
    assign _47 = _44 & _34;
    assign _48 = _26 & _47;
    assign _44 = ~ _27;
    assign _45 = _44 & _30;
    assign _46 = _26 & _45;
    assign _41 = _37 & _33;
    assign _42 = _27 & _41;
    assign _43 = _26 & _42;
    assign _37 = ~ _28;
    assign _38 = _37 & _29;
    assign _39 = _27 & _38;
    assign _40 = _26 & _39;
    assign _33 = ~ _29;
    assign _34 = _28 & _33;
    assign _35 = _27 & _34;
    assign _36 = _26 & _35;
    assign _29 = sub_slot[0:0];
    assign _28 = sub_slot[1:1];
    assign _30 = _28 & _29;
    assign _27 = sub_slot[2:2];
    assign _31 = _27 & _30;
    assign _26 = sub_slot[3:3];
    assign _32 = _26 & _31;
    assign _62 = { _32,
                   _36,
                   _40,
                   _43,
                   _46,
                   _48,
                   _50,
                   _52,
                   _54,
                   _55,
                   _56,
                   _57,
                   _58,
                   _59,
                   _60,
                   _61 };
    assign _63 = sub_valid ? _62 : _247;
    assign _210 = _63[15:15];
    assign _213 = _210 ? sub_dep_mask : _212;
    always @(posedge clk) begin
        if (_108)
            _216 <= _247;
        else
            _216 <= _213;
    end
    assign _23 = _216;
    assign _218 = _23 == _247;
    assign _249 = { _218,
                    _220,
                    _222,
                    _224,
                    _226,
                    _228,
                    _230,
                    _232,
                    _234,
                    _236,
                    _238,
                    _240,
                    _242,
                    _244,
                    _246,
                    _248 };
    assign ready_vec = _249;

endmodule
