// FIFO
// combinational read
// do not assert write when full is asserted

module midi_fifo
  #(parameter WIDTH=8,
    parameter DEPTH=4)
  (input wire              clk,
   input wire              rst_n,
   output wire             empty,
   output wire             full,
   input wire              write,
   input wire [WIDTH-1:0]  wdata,
   input wire              read,
   output wire [WIDTH-1:0] rdata);

  generate
    if(((DEPTH-1) & DEPTH) != 0) depth_must_be_power_of_2 err();
  endgenerate

  logic [WIDTH-1:0] storage [DEPTH];

  logic [$clog2(DEPTH):0] rptr, wptr;
  wire [$clog2(DEPTH)-1:0] rlo, wlo;
  wire                     rhi, whi;
  assign {rhi, rlo} = rptr;
  assign {whi, wlo} = wptr;

  assign rdata = storage[rlo];
  wire idx_match = rlo == wlo;
  wire rolled_over = rhi ^ whi;
  assign full  = idx_match & rolled_over;
  assign empty = idx_match & ~rolled_over;

  always @(posedge clk) begin
    if(~rst_n) begin
      rptr <= '0;
      wptr <= '0;
    end else begin
      if(write) begin
        storage[wlo] <= wdata;
        wptr <= wptr + 1;
      end
      if(read) begin
        rptr <= rptr + 1;
      end
    end
  end
endmodule
