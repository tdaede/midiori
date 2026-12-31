`default_nettype none

module adpcm_tb;
  logic clk;
  logic rst_n;
  logic [2:0] chan_idx;
  logic [3:0] nybble;
  logic clear;
  logic start;
  logic tag;
  logic [11:0] audio;
  logic valid;
  logic idle;

  localparam LEN = 'h319424;
  localparam FOOTER_LEN = 24*2;
  localparam NUM_SAMPLES = 96;

  logic [7:0] compressed[LEN];
  logic [15:0] decompressed[LEN*2];

  string outname;

  int unsigned base;
  shortint unsigned len;
  int sample;

  initial begin
`ifdef DUMP
    $dumpfile("adpcm.fst");
    $dumpvars();
`endif
    clk = '0;
    start = '0;
    clear = '0;
    tag = '0;
    rst_n = 1'b0;
    $readmemh("oki/evange.hex", compressed);
    @(posedge clk);
    @(posedge clk);
    rst_n = 1'b1;
    chan_idx = '0;
    for(int i = 0; i < NUM_SAMPLES; i++) begin
      $display("sample %d", i);
      clear = 1'b1;
      base = {compressed[i*8+0], compressed[i*8+1],
              compressed[i*8+2],compressed[i*8+3]};
      len = {compressed[i*8+6], compressed[i*8+7]};
      len *= 2;
      assert({compressed[i*8+4], compressed[i*8+5]} == '0);
      if(len == '0) continue;

      while(!idle) @(posedge clk);
      clear = 1'b1;
      for(int j = 0; j < len; j++) begin
        while(!idle) @(posedge clk);
        nybble = 4'(compressed[base + j/2] >> {j[0], 2'b00});
        tag = j[0];
        start = 1'b1;
        @(posedge clk) #0;
        start = 1'b0;
        clear = 1'b0;
        while(!valid) @(posedge clk) #0;
        sample = $signed(audio)*8;
        decompressed[j] = sample;
      end
      // match pdx2wav for verification
      for(int j = 0; j < FOOTER_LEN; j++) begin
        while(!idle) @(posedge clk);
        nybble = j[0] ? 4'h0 : 4'h8;
        tag = j[0];
        start = 1'b1;
        @(posedge clk) #0;
        start = 1'b0;
        clear = 1'b0;
        while(!valid) @(posedge clk) #0;
        sample = $signed(audio)*8;
        // match pdx2wav scaling
        decompressed[len+j] = sample;
      end
      $sformat(outname, "oki/%03d.out.hex", i);
      $writememh(outname, decompressed, 0, len + FOOTER_LEN - 1);
    end
    $finish;
  end
  initial forever #5 clk = ~clk;


  adpcm_decoder adpcm_decoder(.clk24(clk),
                              .rst24_n(rst_n),
                              .chan_idx,
                              .nybble,
                              .clear,
                              .start,
                              .tag,
                              .audio,
                              .valid,
                              .idle);
endmodule
`default_nettype wire
