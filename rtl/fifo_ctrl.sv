`default_nettype none

// control logic for a FIFO with external memory
// FIFO must never be pushed to full, we cannot detect it
// this is an resource reduction trick
module fifo_ctrl #(parameter LOGDEPTH=3)
  (input wire clk,
   input wire rst_n,
   input wire pop,
   input wire push,
   input wire clr,
   output logic [LOGDEPTH-1:0] rd_idx,
   output logic [LOGDEPTH-1:0] wr_idx,
   output logic empty);

  assign empty = rd_idx == wr_idx;

  always @(posedge clk) begin
    if(!rst_n) begin
      rd_idx <= '0;
      wr_idx <= '0;
    end else begin
      if(clr) begin
        // If the FIFO is drained, we instantly empty it by adjusting the
        // write pointer. This avoids disturbing an in-progress read.
        wr_idx <= rd_idx;
      end else begin
        if(push) wr_idx <= wr_idx + LOGDEPTH'(1);
        if(pop) rd_idx <= rd_idx + LOGDEPTH'(1);
      end
    end
  end
endmodule

`default_nettype wire
