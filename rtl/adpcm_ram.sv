`default_nettype none

// special RAM with initializer for combined ADPCM step LUT and state storage
module adpcm_ram(input wire rclk,
                 input wire re,
                 input wire [7:0] raddr,
                 output logic [15:0] rdata,
                 input wire wclk,
                 input wire we,
                 input wire [7:0] waddr,
                 input wire [15:0] wdata);

  (* ram_style = "block" *)
  (* no_rw_check *)
  logic [15:0] mem [256];

  initial begin
    mem[0] = 16'd16;
    mem[1] = 16'd17;
    mem[2] = 16'd19;
    mem[3] = 16'd21;
    mem[4] = 16'd23;
    mem[5] = 16'd25;
    mem[6] = 16'd28;
    mem[7] = 16'd31;
    mem[8] = 16'd34;
    mem[9] = 16'd37;
    mem[10] = 16'd41;
    mem[11] = 16'd45;
    mem[12] = 16'd50;
    mem[13] = 16'd55;
    mem[14] = 16'd60;
    mem[15] = 16'd66;
    mem[16] = 16'd73;
    mem[17] = 16'd80;
    mem[18] = 16'd88;
    mem[19] = 16'd97;
    mem[20] = 16'd107;
    mem[21] = 16'd118;
    mem[22] = 16'd130;
    mem[23] = 16'd143;
    mem[24] = 16'd157;
    mem[25] = 16'd173;
    mem[26] = 16'd190;
    mem[27] = 16'd209;
    mem[28] = 16'd230;
    mem[29] = 16'd253;
    mem[30] = 16'd279;
    mem[31] = 16'd307;
    mem[32] = 16'd337;
    mem[33] = 16'd371;
    mem[34] = 16'd408;
    mem[35] = 16'd449;
    mem[36] = 16'd494;
    mem[37] = 16'd544;
    mem[38] = 16'd598;
    mem[39] = 16'd658;
    mem[40] = 16'd724;
    mem[41] = 16'd796;
    mem[42] = 16'd876;
    mem[43] = 16'd963;
    mem[44] = 16'd1060;
    mem[45] = 16'd1166;
    mem[46] = 16'd1282;
    mem[47] = 16'd1411;
    mem[48] = 16'd1552;
    for(int i = 49; i < 256; i++) mem[i] = '0;
  end

  always_ff @(posedge rclk) begin
    if(we) mem[waddr] <= wdata;
    if(re) rdata <= mem[raddr];
    if(we && re && raddr == waddr) rdata <= 'x;
  end
endmodule

`default_nettype wire
