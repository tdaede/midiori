`default_nettype none

module i2s_tb;
  logic clk24;
  logic rst_n;
  logic [31:0] in_l;
  logic [31:0] in_r;
  logic smute;
  logic bick;
  logic sdti;
  logic lrck;

  i2s_tx i2s_tx(.*);

  initial begin
    $dumpfile("dump.vcd");
    $dumpvars();
    clk24 = 1'b0;
    rst_n = 1'b0;
    in_l = 32'hCAFEBABE;
    in_r = 32'hDEADBEEF;
    #10;
    rst_n = 1'b1;
    #10000;
    $finish;
  end

  initial forever #5 clk24 = ~clk24;
endmodule

`default_nettype wire
