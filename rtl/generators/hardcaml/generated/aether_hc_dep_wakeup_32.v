module aether_hc_dep_wakeup_32 (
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
    input [31:0] sub_dep_mask;
    input [4:0] done_id;
    input done_valid;
    input [4:0] sub_slot;
    input sub_valid;
    output [31:0] ready_vec;

    wire [31:0] _475;
    wire [31:0] _188;
    wire [31:0] _189;
    wire _114;
    wire [31:0] _190;
    reg [31:0] _195;
    wire [31:0] _1;
    wire _476;
    wire [31:0] _197;
    wire [31:0] _198;
    wire _196;
    wire [31:0] _199;
    reg [31:0] _202;
    wire [31:0] _2;
    wire _474;
    wire [31:0] _204;
    wire [31:0] _205;
    wire _203;
    wire [31:0] _206;
    reg [31:0] _209;
    wire [31:0] _3;
    wire _472;
    wire [31:0] _211;
    wire [31:0] _212;
    wire _210;
    wire [31:0] _213;
    reg [31:0] _216;
    wire [31:0] _4;
    wire _470;
    wire [31:0] _218;
    wire [31:0] _219;
    wire _217;
    wire [31:0] _220;
    reg [31:0] _223;
    wire [31:0] _5;
    wire _468;
    wire [31:0] _225;
    wire [31:0] _226;
    wire _224;
    wire [31:0] _227;
    reg [31:0] _230;
    wire [31:0] _6;
    wire _466;
    wire [31:0] _232;
    wire [31:0] _233;
    wire _231;
    wire [31:0] _234;
    reg [31:0] _237;
    wire [31:0] _7;
    wire _464;
    wire [31:0] _239;
    wire [31:0] _240;
    wire _238;
    wire [31:0] _241;
    reg [31:0] _244;
    wire [31:0] _8;
    wire _462;
    wire [31:0] _246;
    wire [31:0] _247;
    wire _245;
    wire [31:0] _248;
    reg [31:0] _251;
    wire [31:0] _9;
    wire _460;
    wire [31:0] _253;
    wire [31:0] _254;
    wire _252;
    wire [31:0] _255;
    reg [31:0] _258;
    wire [31:0] _10;
    wire _458;
    wire [31:0] _260;
    wire [31:0] _261;
    wire _259;
    wire [31:0] _262;
    reg [31:0] _265;
    wire [31:0] _11;
    wire _456;
    wire [31:0] _267;
    wire [31:0] _268;
    wire _266;
    wire [31:0] _269;
    reg [31:0] _272;
    wire [31:0] _12;
    wire _454;
    wire [31:0] _274;
    wire [31:0] _275;
    wire _273;
    wire [31:0] _276;
    reg [31:0] _279;
    wire [31:0] _13;
    wire _452;
    wire [31:0] _281;
    wire [31:0] _282;
    wire _280;
    wire [31:0] _283;
    reg [31:0] _286;
    wire [31:0] _14;
    wire _450;
    wire [31:0] _288;
    wire [31:0] _289;
    wire _287;
    wire [31:0] _290;
    reg [31:0] _293;
    wire [31:0] _15;
    wire _448;
    wire [31:0] _295;
    wire [31:0] _296;
    wire _294;
    wire [31:0] _297;
    reg [31:0] _300;
    wire [31:0] _16;
    wire _446;
    wire [31:0] _302;
    wire [31:0] _303;
    wire _301;
    wire [31:0] _304;
    reg [31:0] _307;
    wire [31:0] _17;
    wire _444;
    wire [31:0] _309;
    wire [31:0] _310;
    wire _308;
    wire [31:0] _311;
    reg [31:0] _314;
    wire [31:0] _18;
    wire _442;
    wire [31:0] _316;
    wire [31:0] _317;
    wire _315;
    wire [31:0] _318;
    reg [31:0] _321;
    wire [31:0] _19;
    wire _440;
    wire [31:0] _323;
    wire [31:0] _324;
    wire _322;
    wire [31:0] _325;
    reg [31:0] _328;
    wire [31:0] _20;
    wire _438;
    wire [31:0] _330;
    wire [31:0] _331;
    wire _329;
    wire [31:0] _332;
    reg [31:0] _335;
    wire [31:0] _21;
    wire _436;
    wire [31:0] _337;
    wire [31:0] _338;
    wire _336;
    wire [31:0] _339;
    reg [31:0] _342;
    wire [31:0] _22;
    wire _434;
    wire [31:0] _344;
    wire [31:0] _345;
    wire _343;
    wire [31:0] _346;
    reg [31:0] _349;
    wire [31:0] _23;
    wire _432;
    wire [31:0] _351;
    wire [31:0] _352;
    wire _350;
    wire [31:0] _353;
    reg [31:0] _356;
    wire [31:0] _24;
    wire _430;
    wire [31:0] _358;
    wire [31:0] _359;
    wire _357;
    wire [31:0] _360;
    reg [31:0] _363;
    wire [31:0] _25;
    wire _428;
    wire [31:0] _365;
    wire [31:0] _366;
    wire _364;
    wire [31:0] _367;
    reg [31:0] _370;
    wire [31:0] _26;
    wire _426;
    wire [31:0] _372;
    wire [31:0] _373;
    wire _371;
    wire [31:0] _374;
    reg [31:0] _377;
    wire [31:0] _27;
    wire _424;
    wire [31:0] _379;
    wire [31:0] _380;
    wire _378;
    wire [31:0] _381;
    reg [31:0] _384;
    wire [31:0] _28;
    wire _422;
    wire [31:0] _386;
    wire [31:0] _387;
    wire _385;
    wire [31:0] _388;
    reg [31:0] _391;
    wire [31:0] _29;
    wire _420;
    wire [31:0] _393;
    wire [31:0] _394;
    wire _392;
    wire [31:0] _395;
    reg [31:0] _398;
    wire [31:0] _30;
    wire _418;
    wire [31:0] _400;
    wire [31:0] _401;
    wire _399;
    wire [31:0] _402;
    reg [31:0] _405;
    wire [31:0] _31;
    wire _416;
    wire vdd;
    wire _192;
    wire _185;
    wire _184;
    wire _183;
    wire _182;
    wire _181;
    wire _180;
    wire _179;
    wire _178;
    wire _177;
    wire _176;
    wire _175;
    wire _174;
    wire _173;
    wire _172;
    wire _171;
    wire _169;
    wire _170;
    wire _167;
    wire _168;
    wire _165;
    wire _166;
    wire _163;
    wire _164;
    wire _161;
    wire _162;
    wire _159;
    wire _160;
    wire _157;
    wire _158;
    wire _155;
    wire _156;
    wire _152;
    wire _153;
    wire _154;
    wire _149;
    wire _150;
    wire _151;
    wire _146;
    wire _147;
    wire _148;
    wire _143;
    wire _144;
    wire _145;
    wire _139;
    wire _140;
    wire _141;
    wire _142;
    wire _135;
    wire _136;
    wire _137;
    wire _138;
    wire _130;
    wire _131;
    wire _132;
    wire _133;
    wire _134;
    wire _125;
    wire _126;
    wire _127;
    wire _128;
    wire _129;
    wire _120;
    wire _119;
    wire _121;
    wire _118;
    wire _122;
    wire _117;
    wire _123;
    wire _116;
    wire _124;
    wire [31:0] _186;
    wire [31:0] _187;
    wire [31:0] _407;
    wire [31:0] _408;
    wire _111;
    wire _110;
    wire _109;
    wire _108;
    wire _107;
    wire _106;
    wire _105;
    wire _104;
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
    wire _87;
    wire _88;
    wire _85;
    wire _86;
    wire _83;
    wire _84;
    wire _81;
    wire _82;
    wire _78;
    wire _79;
    wire _80;
    wire _75;
    wire _76;
    wire _77;
    wire _72;
    wire _73;
    wire _74;
    wire _69;
    wire _70;
    wire _71;
    wire _65;
    wire _66;
    wire _67;
    wire _68;
    wire _61;
    wire _62;
    wire _63;
    wire _64;
    wire _56;
    wire _57;
    wire _58;
    wire _59;
    wire _60;
    wire _51;
    wire _52;
    wire _53;
    wire _54;
    wire _55;
    wire _46;
    wire _45;
    wire _47;
    wire _44;
    wire _48;
    wire _43;
    wire _49;
    wire _42;
    wire _50;
    wire [31:0] _112;
    wire [31:0] _113;
    wire _406;
    wire [31:0] _409;
    reg [31:0] _412;
    wire [31:0] _39;
    wire _414;
    wire [31:0] _477;
    assign _475 = 32'b00000000000000000000000000000000;
    assign _188 = ~ _187;
    assign _189 = _1 & _188;
    assign _114 = _113[0:0];
    assign _190 = _114 ? sub_dep_mask : _189;
    always @(posedge clk) begin
        if (_192)
            _195 <= _475;
        else
            _195 <= _190;
    end
    assign _1 = _195;
    assign _476 = _1 == _475;
    assign _197 = ~ _187;
    assign _198 = _2 & _197;
    assign _196 = _113[1:1];
    assign _199 = _196 ? sub_dep_mask : _198;
    always @(posedge clk) begin
        if (_192)
            _202 <= _475;
        else
            _202 <= _199;
    end
    assign _2 = _202;
    assign _474 = _2 == _475;
    assign _204 = ~ _187;
    assign _205 = _3 & _204;
    assign _203 = _113[2:2];
    assign _206 = _203 ? sub_dep_mask : _205;
    always @(posedge clk) begin
        if (_192)
            _209 <= _475;
        else
            _209 <= _206;
    end
    assign _3 = _209;
    assign _472 = _3 == _475;
    assign _211 = ~ _187;
    assign _212 = _4 & _211;
    assign _210 = _113[3:3];
    assign _213 = _210 ? sub_dep_mask : _212;
    always @(posedge clk) begin
        if (_192)
            _216 <= _475;
        else
            _216 <= _213;
    end
    assign _4 = _216;
    assign _470 = _4 == _475;
    assign _218 = ~ _187;
    assign _219 = _5 & _218;
    assign _217 = _113[4:4];
    assign _220 = _217 ? sub_dep_mask : _219;
    always @(posedge clk) begin
        if (_192)
            _223 <= _475;
        else
            _223 <= _220;
    end
    assign _5 = _223;
    assign _468 = _5 == _475;
    assign _225 = ~ _187;
    assign _226 = _6 & _225;
    assign _224 = _113[5:5];
    assign _227 = _224 ? sub_dep_mask : _226;
    always @(posedge clk) begin
        if (_192)
            _230 <= _475;
        else
            _230 <= _227;
    end
    assign _6 = _230;
    assign _466 = _6 == _475;
    assign _232 = ~ _187;
    assign _233 = _7 & _232;
    assign _231 = _113[6:6];
    assign _234 = _231 ? sub_dep_mask : _233;
    always @(posedge clk) begin
        if (_192)
            _237 <= _475;
        else
            _237 <= _234;
    end
    assign _7 = _237;
    assign _464 = _7 == _475;
    assign _239 = ~ _187;
    assign _240 = _8 & _239;
    assign _238 = _113[7:7];
    assign _241 = _238 ? sub_dep_mask : _240;
    always @(posedge clk) begin
        if (_192)
            _244 <= _475;
        else
            _244 <= _241;
    end
    assign _8 = _244;
    assign _462 = _8 == _475;
    assign _246 = ~ _187;
    assign _247 = _9 & _246;
    assign _245 = _113[8:8];
    assign _248 = _245 ? sub_dep_mask : _247;
    always @(posedge clk) begin
        if (_192)
            _251 <= _475;
        else
            _251 <= _248;
    end
    assign _9 = _251;
    assign _460 = _9 == _475;
    assign _253 = ~ _187;
    assign _254 = _10 & _253;
    assign _252 = _113[9:9];
    assign _255 = _252 ? sub_dep_mask : _254;
    always @(posedge clk) begin
        if (_192)
            _258 <= _475;
        else
            _258 <= _255;
    end
    assign _10 = _258;
    assign _458 = _10 == _475;
    assign _260 = ~ _187;
    assign _261 = _11 & _260;
    assign _259 = _113[10:10];
    assign _262 = _259 ? sub_dep_mask : _261;
    always @(posedge clk) begin
        if (_192)
            _265 <= _475;
        else
            _265 <= _262;
    end
    assign _11 = _265;
    assign _456 = _11 == _475;
    assign _267 = ~ _187;
    assign _268 = _12 & _267;
    assign _266 = _113[11:11];
    assign _269 = _266 ? sub_dep_mask : _268;
    always @(posedge clk) begin
        if (_192)
            _272 <= _475;
        else
            _272 <= _269;
    end
    assign _12 = _272;
    assign _454 = _12 == _475;
    assign _274 = ~ _187;
    assign _275 = _13 & _274;
    assign _273 = _113[12:12];
    assign _276 = _273 ? sub_dep_mask : _275;
    always @(posedge clk) begin
        if (_192)
            _279 <= _475;
        else
            _279 <= _276;
    end
    assign _13 = _279;
    assign _452 = _13 == _475;
    assign _281 = ~ _187;
    assign _282 = _14 & _281;
    assign _280 = _113[13:13];
    assign _283 = _280 ? sub_dep_mask : _282;
    always @(posedge clk) begin
        if (_192)
            _286 <= _475;
        else
            _286 <= _283;
    end
    assign _14 = _286;
    assign _450 = _14 == _475;
    assign _288 = ~ _187;
    assign _289 = _15 & _288;
    assign _287 = _113[14:14];
    assign _290 = _287 ? sub_dep_mask : _289;
    always @(posedge clk) begin
        if (_192)
            _293 <= _475;
        else
            _293 <= _290;
    end
    assign _15 = _293;
    assign _448 = _15 == _475;
    assign _295 = ~ _187;
    assign _296 = _16 & _295;
    assign _294 = _113[15:15];
    assign _297 = _294 ? sub_dep_mask : _296;
    always @(posedge clk) begin
        if (_192)
            _300 <= _475;
        else
            _300 <= _297;
    end
    assign _16 = _300;
    assign _446 = _16 == _475;
    assign _302 = ~ _187;
    assign _303 = _17 & _302;
    assign _301 = _113[16:16];
    assign _304 = _301 ? sub_dep_mask : _303;
    always @(posedge clk) begin
        if (_192)
            _307 <= _475;
        else
            _307 <= _304;
    end
    assign _17 = _307;
    assign _444 = _17 == _475;
    assign _309 = ~ _187;
    assign _310 = _18 & _309;
    assign _308 = _113[17:17];
    assign _311 = _308 ? sub_dep_mask : _310;
    always @(posedge clk) begin
        if (_192)
            _314 <= _475;
        else
            _314 <= _311;
    end
    assign _18 = _314;
    assign _442 = _18 == _475;
    assign _316 = ~ _187;
    assign _317 = _19 & _316;
    assign _315 = _113[18:18];
    assign _318 = _315 ? sub_dep_mask : _317;
    always @(posedge clk) begin
        if (_192)
            _321 <= _475;
        else
            _321 <= _318;
    end
    assign _19 = _321;
    assign _440 = _19 == _475;
    assign _323 = ~ _187;
    assign _324 = _20 & _323;
    assign _322 = _113[19:19];
    assign _325 = _322 ? sub_dep_mask : _324;
    always @(posedge clk) begin
        if (_192)
            _328 <= _475;
        else
            _328 <= _325;
    end
    assign _20 = _328;
    assign _438 = _20 == _475;
    assign _330 = ~ _187;
    assign _331 = _21 & _330;
    assign _329 = _113[20:20];
    assign _332 = _329 ? sub_dep_mask : _331;
    always @(posedge clk) begin
        if (_192)
            _335 <= _475;
        else
            _335 <= _332;
    end
    assign _21 = _335;
    assign _436 = _21 == _475;
    assign _337 = ~ _187;
    assign _338 = _22 & _337;
    assign _336 = _113[21:21];
    assign _339 = _336 ? sub_dep_mask : _338;
    always @(posedge clk) begin
        if (_192)
            _342 <= _475;
        else
            _342 <= _339;
    end
    assign _22 = _342;
    assign _434 = _22 == _475;
    assign _344 = ~ _187;
    assign _345 = _23 & _344;
    assign _343 = _113[22:22];
    assign _346 = _343 ? sub_dep_mask : _345;
    always @(posedge clk) begin
        if (_192)
            _349 <= _475;
        else
            _349 <= _346;
    end
    assign _23 = _349;
    assign _432 = _23 == _475;
    assign _351 = ~ _187;
    assign _352 = _24 & _351;
    assign _350 = _113[23:23];
    assign _353 = _350 ? sub_dep_mask : _352;
    always @(posedge clk) begin
        if (_192)
            _356 <= _475;
        else
            _356 <= _353;
    end
    assign _24 = _356;
    assign _430 = _24 == _475;
    assign _358 = ~ _187;
    assign _359 = _25 & _358;
    assign _357 = _113[24:24];
    assign _360 = _357 ? sub_dep_mask : _359;
    always @(posedge clk) begin
        if (_192)
            _363 <= _475;
        else
            _363 <= _360;
    end
    assign _25 = _363;
    assign _428 = _25 == _475;
    assign _365 = ~ _187;
    assign _366 = _26 & _365;
    assign _364 = _113[25:25];
    assign _367 = _364 ? sub_dep_mask : _366;
    always @(posedge clk) begin
        if (_192)
            _370 <= _475;
        else
            _370 <= _367;
    end
    assign _26 = _370;
    assign _426 = _26 == _475;
    assign _372 = ~ _187;
    assign _373 = _27 & _372;
    assign _371 = _113[26:26];
    assign _374 = _371 ? sub_dep_mask : _373;
    always @(posedge clk) begin
        if (_192)
            _377 <= _475;
        else
            _377 <= _374;
    end
    assign _27 = _377;
    assign _424 = _27 == _475;
    assign _379 = ~ _187;
    assign _380 = _28 & _379;
    assign _378 = _113[27:27];
    assign _381 = _378 ? sub_dep_mask : _380;
    always @(posedge clk) begin
        if (_192)
            _384 <= _475;
        else
            _384 <= _381;
    end
    assign _28 = _384;
    assign _422 = _28 == _475;
    assign _386 = ~ _187;
    assign _387 = _29 & _386;
    assign _385 = _113[28:28];
    assign _388 = _385 ? sub_dep_mask : _387;
    always @(posedge clk) begin
        if (_192)
            _391 <= _475;
        else
            _391 <= _388;
    end
    assign _29 = _391;
    assign _420 = _29 == _475;
    assign _393 = ~ _187;
    assign _394 = _30 & _393;
    assign _392 = _113[29:29];
    assign _395 = _392 ? sub_dep_mask : _394;
    always @(posedge clk) begin
        if (_192)
            _398 <= _475;
        else
            _398 <= _395;
    end
    assign _30 = _398;
    assign _418 = _30 == _475;
    assign _400 = ~ _187;
    assign _401 = _31 & _400;
    assign _399 = _113[30:30];
    assign _402 = _399 ? sub_dep_mask : _401;
    always @(posedge clk) begin
        if (_192)
            _405 <= _475;
        else
            _405 <= _402;
    end
    assign _31 = _405;
    assign _416 = _31 == _475;
    assign vdd = 1'b1;
    assign _192 = ~ rst_n;
    assign _185 = _169 & _167;
    assign _184 = _169 & _165;
    assign _183 = _169 & _163;
    assign _182 = _169 & _161;
    assign _181 = _169 & _159;
    assign _180 = _169 & _157;
    assign _179 = _169 & _155;
    assign _178 = _169 & _153;
    assign _177 = _169 & _150;
    assign _176 = _169 & _147;
    assign _175 = _169 & _144;
    assign _174 = _169 & _141;
    assign _173 = _169 & _137;
    assign _172 = _169 & _133;
    assign _171 = _169 & _128;
    assign _169 = ~ _116;
    assign _170 = _169 & _123;
    assign _167 = _152 & _149;
    assign _168 = _116 & _167;
    assign _165 = _152 & _146;
    assign _166 = _116 & _165;
    assign _163 = _152 & _143;
    assign _164 = _116 & _163;
    assign _161 = _152 & _140;
    assign _162 = _116 & _161;
    assign _159 = _152 & _136;
    assign _160 = _116 & _159;
    assign _157 = _152 & _132;
    assign _158 = _116 & _157;
    assign _155 = _152 & _127;
    assign _156 = _116 & _155;
    assign _152 = ~ _117;
    assign _153 = _152 & _122;
    assign _154 = _116 & _153;
    assign _149 = _139 & _135;
    assign _150 = _117 & _149;
    assign _151 = _116 & _150;
    assign _146 = _139 & _131;
    assign _147 = _117 & _146;
    assign _148 = _116 & _147;
    assign _143 = _139 & _126;
    assign _144 = _117 & _143;
    assign _145 = _116 & _144;
    assign _139 = ~ _118;
    assign _140 = _139 & _121;
    assign _141 = _117 & _140;
    assign _142 = _116 & _141;
    assign _135 = _130 & _125;
    assign _136 = _118 & _135;
    assign _137 = _117 & _136;
    assign _138 = _116 & _137;
    assign _130 = ~ _119;
    assign _131 = _130 & _120;
    assign _132 = _118 & _131;
    assign _133 = _117 & _132;
    assign _134 = _116 & _133;
    assign _125 = ~ _120;
    assign _126 = _119 & _125;
    assign _127 = _118 & _126;
    assign _128 = _117 & _127;
    assign _129 = _116 & _128;
    assign _120 = done_id[0:0];
    assign _119 = done_id[1:1];
    assign _121 = _119 & _120;
    assign _118 = done_id[2:2];
    assign _122 = _118 & _121;
    assign _117 = done_id[3:3];
    assign _123 = _117 & _122;
    assign _116 = done_id[4:4];
    assign _124 = _116 & _123;
    assign _186 = { _124,
                    _129,
                    _134,
                    _138,
                    _142,
                    _145,
                    _148,
                    _151,
                    _154,
                    _156,
                    _158,
                    _160,
                    _162,
                    _164,
                    _166,
                    _168,
                    _170,
                    _171,
                    _172,
                    _173,
                    _174,
                    _175,
                    _176,
                    _177,
                    _178,
                    _179,
                    _180,
                    _181,
                    _182,
                    _183,
                    _184,
                    _185 };
    assign _187 = done_valid ? _186 : _475;
    assign _407 = ~ _187;
    assign _408 = _39 & _407;
    assign _111 = _95 & _93;
    assign _110 = _95 & _91;
    assign _109 = _95 & _89;
    assign _108 = _95 & _87;
    assign _107 = _95 & _85;
    assign _106 = _95 & _83;
    assign _105 = _95 & _81;
    assign _104 = _95 & _79;
    assign _103 = _95 & _76;
    assign _102 = _95 & _73;
    assign _101 = _95 & _70;
    assign _100 = _95 & _67;
    assign _99 = _95 & _63;
    assign _98 = _95 & _59;
    assign _97 = _95 & _54;
    assign _95 = ~ _42;
    assign _96 = _95 & _49;
    assign _93 = _78 & _75;
    assign _94 = _42 & _93;
    assign _91 = _78 & _72;
    assign _92 = _42 & _91;
    assign _89 = _78 & _69;
    assign _90 = _42 & _89;
    assign _87 = _78 & _66;
    assign _88 = _42 & _87;
    assign _85 = _78 & _62;
    assign _86 = _42 & _85;
    assign _83 = _78 & _58;
    assign _84 = _42 & _83;
    assign _81 = _78 & _53;
    assign _82 = _42 & _81;
    assign _78 = ~ _43;
    assign _79 = _78 & _48;
    assign _80 = _42 & _79;
    assign _75 = _65 & _61;
    assign _76 = _43 & _75;
    assign _77 = _42 & _76;
    assign _72 = _65 & _57;
    assign _73 = _43 & _72;
    assign _74 = _42 & _73;
    assign _69 = _65 & _52;
    assign _70 = _43 & _69;
    assign _71 = _42 & _70;
    assign _65 = ~ _44;
    assign _66 = _65 & _47;
    assign _67 = _43 & _66;
    assign _68 = _42 & _67;
    assign _61 = _56 & _51;
    assign _62 = _44 & _61;
    assign _63 = _43 & _62;
    assign _64 = _42 & _63;
    assign _56 = ~ _45;
    assign _57 = _56 & _46;
    assign _58 = _44 & _57;
    assign _59 = _43 & _58;
    assign _60 = _42 & _59;
    assign _51 = ~ _46;
    assign _52 = _45 & _51;
    assign _53 = _44 & _52;
    assign _54 = _43 & _53;
    assign _55 = _42 & _54;
    assign _46 = sub_slot[0:0];
    assign _45 = sub_slot[1:1];
    assign _47 = _45 & _46;
    assign _44 = sub_slot[2:2];
    assign _48 = _44 & _47;
    assign _43 = sub_slot[3:3];
    assign _49 = _43 & _48;
    assign _42 = sub_slot[4:4];
    assign _50 = _42 & _49;
    assign _112 = { _50,
                    _55,
                    _60,
                    _64,
                    _68,
                    _71,
                    _74,
                    _77,
                    _80,
                    _82,
                    _84,
                    _86,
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
                    _103,
                    _104,
                    _105,
                    _106,
                    _107,
                    _108,
                    _109,
                    _110,
                    _111 };
    assign _113 = sub_valid ? _112 : _475;
    assign _406 = _113[31:31];
    assign _409 = _406 ? sub_dep_mask : _408;
    always @(posedge clk) begin
        if (_192)
            _412 <= _475;
        else
            _412 <= _409;
    end
    assign _39 = _412;
    assign _414 = _39 == _475;
    assign _477 = { _414,
                    _416,
                    _418,
                    _420,
                    _422,
                    _424,
                    _426,
                    _428,
                    _430,
                    _432,
                    _434,
                    _436,
                    _438,
                    _440,
                    _442,
                    _444,
                    _446,
                    _448,
                    _450,
                    _452,
                    _454,
                    _456,
                    _458,
                    _460,
                    _462,
                    _464,
                    _466,
                    _468,
                    _470,
                    _472,
                    _474,
                    _476 };
    assign ready_vec = _477;

endmodule
