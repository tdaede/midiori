`default_nettype none

module edge_detector #(parameter NEG=0)
  (input wire clk,
   input wire d,
   output wire q);
  logic prev_d;
  assign q = (NEG) ? (~d & prev_d) : (d & ~prev_d);
  always_ff @(posedge clk) prev_d <= d;
endmodule

`default_nettype wire
