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
  logic [15:0]   data_out, data_in;

  task write_reg(input logic [1:0] reg_num, input logic [15:0] data);
    ab    = BASE_ADDR[23:1] | reg_num;
    data_in = data;
    rw      = '0;
    lds_n   = '0;
    as_n    = '0;
    @(negedge dtack_n);
    as_n = 1'b1;
    @(posedge dtack_n);
  endtask
  assign iddir = ~rw;

  logic clk24;
  logic clk10;

  module top(input wire         clk16,
           input wire         clk24,
           input wire         clk10,
           inout wire [23:1]  ab,
           inout wire [15:0]  db,
           input wire         as_n,
           output logic       as_drv_n,
           input wire         lds_n,
           output logic       lds_drv_n,
           input wire         uds_n,
           output logic       uds_drv_n,
           input wire         rw,
           output logic       rw_drv,
           input wire         dtack_n,
           output logic       dtack_drv_n,
           input wire         iddir,
           output logic       irq2_n,
           output logic       irq4_n,
           input wire         iack2_n,
           input wire         iack4_n,
           input wire         exreset_n,
           output logic       br_n,
           input wire         bg_n,
           output logic       bgack_n,
           output logic       addr_dir,
           output logic       data_dir,
           output logic       xltr_oe_n,
           output logic       exown_drv_n,
           output logic       expcl_n,
           output logic [2:0] fc,
           output logic       bick,
           output logic       smute,
           output logic       lrck,
           output logic       sdti);

  top top(.*);

  initial begin
    $dumpfile("dump.lxt");
    $dumpvars(0, tb);
    clk10     = '0;
    clk24     = '0;
    exreset_n = '0;

    addr      = '0;
    data_in   = '0;

    as_n      = '1;
    lds_n     = '1;
    rw        = '1;

    iack2_n   = '1;
    iack4_n   = '1;

    exreset_n = '0;
    repeat (32) @(posedge clk10);
    exreset_n = 1'b1;
    repeat (32) @(posedge clk10);
    write_reg(2'h0, 16'h0010);
    write_reg(2'h1, 16'h0000);
    write_reg(4'h2, 16'h0008);
    write_reg(4'h3, 16'h0003);
    $finish;
  end

  initial forever begin
    #6 clk10 = ~clk10;
    #10 clk24 = ~clk24;
  end

endmodule

`default_nettype none
