`default_nettype none

// generate I2S signals from stereo 16-bit 48KHz input
module i2s_tx(input wire clk24, // assumes 24.576MHz
              input wire rst24_n,
              input wire [15:0] in_l,
              input wire [15:0] in_r,
              output logic smute,
              output logic bick,
              output logic sdti,
              output logic lrck,
              output logic sample);

  // shift register for output
  logic [31:0] sr;
  // counter from which all downstream timings are derived
  logic [8:0] i2scnt;

  // latch new values on first BICK cycle of LRCK low phase
  wire latch_new = ~|i2scnt[8:3];
  // impending negedge of bick
  wire bick_en = &i2scnt[2:0];

  assign sample = latch_new & bick_en;

  // shift register update values
  wire [31:0] lr_packed = {in_l, in_r};
  wire [31:0] sr_next = {sr[30:0], 1'b0};

  // TODO: is there ever any reason to use this?
  assign smute = 1'b0;
  // to get 48KHz output: BICK=MCLK/8
  assign bick = i2scnt[2];
  // LRCK = BICK/64
  assign lrck = i2scnt[8];
  // SDTI is just MSB of the shift register
  assign sdti = sr[31];

  // skip past LSBs of each word
  wire skip = i2scnt[7];

  // bick has a lot of loads, try to ease retiming
  always @(posedge clk24) begin
    if(!rst24_n) begin
      i2scnt <= '0;
      sr <= '0;
    end else begin
      i2scnt <= i2scnt + 9'h1;
      if(bick_en & !skip) begin
        // if at end of sample pair, latch new data
        // otherwise, just shift out another bit
        sr <= latch_new ? lr_packed : sr_next;
      end
    end
  end
endmodule

`default_nettype wire
