`default_nettype none

module fifo #(parameter LOGDEPTH=3, WIDTH=8) 
  (input wire clk,
   input wire rst_n,
   input wire re,
   input wire we
   input wire [WIDTH-1:0] d,
   output logic [WIDTH-1:0] q,
   output logic full,
   output logic empty);

  logic [LOGDEPTH:0] rd_handle;
  logic [LOGDEPTH:0] wr_handle;

  logic [WIDTH-1:0] data [2**LOGDEPTH];

  wire [LOGDEPTH-1:0] rd_idx = rd_handle[LOGDEPTH-1:0];
  wire [LOGDEPTH-1:0] wr_idx = wr_handle[LOGDEPTH-1:0];

  wire rd_msb = rd_handle[LOGDEPTH];
  wire wr_msb = wr_handle[LOGDEPTH];

  wire match = rd_idx == wr_idx;
  assign full = match & (rd_msb ^ wr_msb);
  assign empty = match & ~(rd_msb ^ wr_msb);

  assign q = data[rd_idx];

  always @(posedge clk) begin
    if(rst_n) begin
      rd_handle <= '0;
      wr_handle <= '0;
    end else begin
      // guard against over/underflow
      if(we && !full) begin
        data[rd_idx] <= d;
        wr_handle <= wr_handle + (LOGDEPTH)'1;
      end
      if(re && !empty) begin
        rd_handle <= rd_handle + (LOGDEPTH)'1;
      end
    end
  end
endmodule

`default_nettype wire
