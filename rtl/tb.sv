`default_nettype wire

module tb;
  logic         clk;
  logic [22:0]  ab;
  logic         as_n;
  logic         lds_n;
  logic         rw;
  logic         dtack_n;
  logic [15:0]  db;
  logic         xltr_oe_n;
  logic         iddir;
  logic         tx;
  logic         irq2_n;
  logic         irq4_n;
  logic         iack2_n;
  logic         iack4_n;
  logic         exreset_n;

  localparam logic [23:0] BASE_ADDR = 24'hEAFA00;
  logic [7:0]   data_out, data_in;

  task write_reg(input logic [3:0] reg_num, input logic [7:0] data);
    ab    = BASE_ADDR[23:1] | reg_num;
    data_in = data;
    rw      = '0;
    lds_n   = '0;
    as_n    = '0;
    @(negedge dtack_n);
    as_n = 1'b1;
    @(posedge dtack_n);

  assign iddir = ~rw;

  wire clk16 = clk;
  wire clk24 = '0;
  wire clk10 = '0;

  top top(.*);
  
  initial begin
    $dumpfile("dump.lxt");
    $dumpvars(0, tb);
    clk       = '0;
    exreset_n = '0;

    addr      = '0;
    data_in   = '0;

    as_n      = '1;
    lds_n     = '1;
    rw        = '1;

    iack2_n   = '1;
    iack4_n   = '1;

    exreset_n = '0;
    repeat (32) @(posedge clk);
    exreset_n = 1'b1;
    repeat (32) @(posedge clk);
    write_reg(4'h1, 8'h00);
    repeat (32) @(posedge clk);
    write_reg(4'h1, 8'h05);
    write_reg(4'h6, 8'h2A);
    $finish;
  end

  initial forever #5 clk = ~clk;

endmodule

`default_nettype none
