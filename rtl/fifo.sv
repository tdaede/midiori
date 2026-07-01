`default_nettype none

module fifo #(parameter LOGDEPTH=3, WIDTH=8)
  (input wire clk,
   input wire rst_n,
   input wire re,
   input wire we,
   input wire clr,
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

  always @(posedge clk) begin
    if(!rst_n) begin
      rd_handle <= '0;
      wr_handle <= '0;
    end else begin
      if(clr) begin
        // TODO: is this sane behavior?
        // the idea is to avoid changing the output when it might be sampled
        // in another domain
        wr_handle <= rd_handle;
      end else begin
        // guard against over/underflow
        if(we && !full) begin
          data[wr_idx] <= d;
          wr_handle <= wr_handle + LOGDEPTH'(1);
        end
        if(re && !empty) begin
          q <= data[rd_idx];
          rd_handle <= rd_handle + LOGDEPTH'(1);
        end
      end
    end
  end
endmodule

`default_nettype wire
