`default_nettype none

module tb;
  logic clk24;
  logic clk20;
  logic clk16;
  logic clk10;
  wire [23:1] ab;
  wire [15:0] db;
  tri1        as_n;
  tri1        lds_n;
  tri1        uds_n;
  tri1        rw;
  tri1        dtack_n;
  logic       dtack_drv_n;
  logic       berr_n;
  logic       iddir;
  logic       irq2_n;
  logic       irq4_n;
  logic       iack2_n;
  logic       iack4_n;
  logic       exreset_n;
  logic       br_n;
  logic       bg_n;
  logic       bgack_n;
  logic       bgack_drv_n;
  logic       addr_dir;
  logic       data_dir;
  logic       xltr_oe_n;
  logic       exown_n;
  logic       exown_drv_n;
  logic       expcl_n;
  logic       exreq_drv_n;
  logic       exack_n;
  logic [2:0] fc;
  logic       bick;
  logic       smute;
  logic       lrck;
  logic       sdti;
  wire [2:1] dip;
  wire midi_in = '0;
  wire midi_out;

  wire sck;
  wire ss;
  wire si;
  wire so = '1;

  logic ram_oe_n;
  logic ram_ce_n;

  logic [23:1] tb_addr;
  logic [15:0] tb_data;
  logic tb_lds_n, tb_uds_n, tb_as_n, tb_rw, tb_dtack_n;

  logic tb_master;
  assign ab = (tb_master) ? tb_addr : 'z;
  assign db = (rw ^ tb_master) ? tb_data : 'z;

  assign bgack_n = bgack_drv_n;

  assign as_n = tb_as_n;
  assign lds_n = tb_lds_n;
  assign uds_n = tb_uds_n;
  assign rw = tb_rw;
  assign dtack_n = (!dtack_drv_n) ? 1'b0 : tb_dtack_n;

  assign dip = 2'b10;

  assign clk16 = 1'b0;

  localparam logic [23:0] BASE_ADDR = 24'hECC000;

  logic [7:0] samples[319424];

  logic [15:0] out_buf;

  task read_mem(input logic [23:1] addr, output logic [15:0] data);
    assert(tb_master);
    tb_addr    = addr;
    tb_rw      = 1'b1;
    tb_lds_n   = '0;
    tb_uds_n   = '0;
    tb_as_n    = '0;
    @(negedge dtack_n);
    data       = db;
    tb_addr    = 'z;
    tb_as_n    = 'z;
    tb_rw      = 'z;
    tb_lds_n   = 'z;
    tb_uds_n   = 'z;
    @(posedge dtack_n);
    @(posedge clk10);
  endtask

  task write_mem(input logic [23:1] addr, input logic [15:0] data);
    assert(tb_master);
    tb_addr    = addr;
    tb_data    = data;
    tb_rw      = 1'b0;
    tb_lds_n   = '0;
    tb_uds_n   = '0;
    tb_as_n    = '0;
    @(negedge dtack_n) #0;
    tb_addr    = 'z;
    tb_as_n    = 'z;
    tb_rw      = 'z;
    tb_lds_n   = 'z;
    tb_uds_n   = 'z;
    @(posedge dtack_n);
    @(posedge clk10);
  endtask


  task write_reg(input logic [7:0] reg_num, input logic [15:0] data);
    assert(tb_master);
    tb_addr    = BASE_ADDR[23:1] | reg_num;
    tb_data    = data;
    tb_rw      = '0;
    tb_lds_n   = '0;
    tb_uds_n   = '0;
    tb_as_n    = '0;
    @(negedge dtack_n) #0;
    @(posedge clk10) #0;
    tb_as_n    = 1'bz;
    tb_rw      = 1'bz;
    tb_lds_n   = 1'bz;
    tb_uds_n   = 1'bz;
    @(posedge dtack_n) #0;
  endtask // write_reg

  task write_reg_l(input logic [7:0] reg_num, input logic [7:0] data);
    assert(tb_master);
    tb_addr    = BASE_ADDR[23:1] | reg_num;
    tb_data    = data;
    tb_rw      = '0;
    tb_lds_n   = '0;
    tb_uds_n   = '1;
    tb_as_n    = '0;
    @(negedge dtack_n);
    @(posedge clk10);
    tb_as_n    = 1'bz;
    tb_rw      = 1'bz;
    tb_lds_n   = 1'bz;
    tb_uds_n   = 1'bz;
    @(posedge dtack_n);
  endtask

  task read_reg(input logic [3:0] reg_num, output logic [15:0] data);
    tb_addr    = BASE_ADDR[23:1] | reg_num;
    tb_rw      = 1'b1;
    tb_lds_n   = '0;
    tb_uds_n   = '0;
    tb_as_n    = '0;
    @(negedge dtack_n);
    data       = db;
    tb_as_n    = 1'bz;
    tb_rw      = 1'bz;
    tb_lds_n   = 1'bz;
    tb_uds_n   = 1'bz;
    @(posedge dtack_n);
    @(posedge clk10);
  endtask

  function automatic logic [15:0] memfunc(input logic [23:1] ab);
    //logic [7:0] hi = {ab[7:1], 1'b0};
    //logic [7:0] lo = {ab[7:1], 1'b1};
    //return {hi, lo};
    return {samples[{ab, 1'b0}], samples[{ab, 1'b1}]};
  endfunction

  assign iddir = ~rw;

  top top(.*);

  bus_arb bus_arb(.clk(clk10),
                  .rst_n(exreset_n),
                  .as_n,
                  .dtack_n,
                  .br_n,
                  .bgack_n,
                  .bg_n);

  assign tb_master = bgack_n;

  always_ff @(posedge clk10) begin
    tb_dtack_n <= 1'b1;
    if(!tb_master && !as_n) begin
      tb_data <= memfunc(ab);
      tb_dtack_n <= 1'b0;
    end
  end

  logic [15:0] rd_tmp;
  initial begin
    $dumpfile("dump.fst");
    $dumpvars(0, tb);
    $readmemh("oki/bos.hex", samples);
    clk10     = '0;
    clk24     = '0;
    exreset_n = '0;

    tb_as_n   = 'z;
    tb_lds_n  = 'z;
    tb_uds_n  = 'z;
    tb_rw     = 'z;

    iack2_n   = '1;
    iack4_n   = '1;

    exreset_n = '0;
    repeat (32) @(posedge clk10);
    exreset_n = 1'b1;
    repeat (32) @(posedge clk10);
    /*
    write_reg_l(8'h48, 8'h90);
    repeat (32) @(posedge clk10);
     */
    write_reg(8'hC2, 16'h0001); // enable native mode
    repeat (32) @(posedge clk10);
    write_reg(8'h82, 16'h0001); // disable DMA
    repeat (32) @(posedge clk10);
    write_reg(8'h80, 16'h00FF); // reset the channels
    repeat (32) @(posedge clk10);
    write_reg(8'h82, 16'h0000); // enable DMA
    repeat (32) @(posedge clk10);
    write_reg(8'h00, 16'h0000); // addr hi
    repeat (32) @(posedge clk10);
    write_reg(8'h01, 16'h0300); // addr lo
    repeat (32) @(posedge clk10);
    write_reg(8'h02, 16'h0000); // len hi
    repeat (32) @(posedge clk10);
    write_reg(8'h03, 16'h0020); // len lo
    repeat (32) @(posedge clk10);
    write_reg(8'h08, 16'h5554); // period
    repeat (32) @(posedge clk10);
    write_reg(8'h09, 16'h0100); // volume
    repeat (32) @(posedge clk10);
    write_reg(8'h0B, 16'h0003); // format
    repeat (32) @(posedge clk10);
    /*
    write_reg(8'hC0, 16'h009F); // SPI
    repeat (32) @(posedge clk10);
    write_reg(8'hC0, 16'h0000);
    repeat (32) @(posedge clk10);
    write_reg(8'hC0, 16'h0000);
    repeat (32) @(posedge clk10);
    write_reg(8'hC0, 16'h8000);
    repeat (32) @(posedge clk10);
     */
    write_reg(8'h81, 16'h0001); // start
    repeat (32) @(posedge clk10);
    for(int i = 0; i < 40000; i++) begin
      /*
       if(tb_master) begin
       //read_mem(23'h100000, rd_tmp);
       //repeat (32) @(posedge clk10);
       write_reg(8'h82, 16'h0001); // DMAINH
       repeat (32) @(posedge clk10) #0;
       write_reg(8'h82, 16'h0000); // DMAINH
       repeat (32) @(posedge clk10);
       //read_reg(4'h2, rd_tmp);
       //if(rd_tmp & 1) $finish;
       @(posedge clk10) #0;
       end
       */
      @(posedge clk10) #0;
    end
    $finish;
  end

  initial forever begin
    #10 clk10 = ~clk10;
  end

  initial forever begin
    #6 clk24 = ~clk24;
  end

  int cycle_count;
  always @(posedge clk24) begin
    if(cycle_count >= 100000) begin
      $fatal(1);
    end
    cycle_count <= cycle_count + 1;
  end

endmodule

module bus_arb(input wire clk,
               input wire rst_n,
               input wire as_n,
               input wire dtack_n,
               input wire br_n,
               input wire bgack_n,
               output logic bg_n);
  wire txn_active = !as_n || !dtack_n;
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      bg_n <= 1'b1;
    end else begin
      if(br_n) begin
        bg_n <= 1'b1;
      end else if(!txn_active && !br_n && bgack_n) begin
        bg_n <= 1'b0;
      end
    end
  end
endmodule


`default_nettype wire
