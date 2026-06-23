`default_nettype none

module toggle_sync(input wire clksrc,
                  input wire clkdst,
                  input wire d,
                  output logic q);
  logic a = 0; // simulation-only reset, not needed for synthesis
  logic b, c;

  always @(posedge clksrc) a <= a ^ d;
  sync #(.N(2)) sync(.clk(clkdst), .d(a), .q(b));
  always@(posedge clkdst) c <= b;
  assign q = b ^ c;
endmodule

`default_nettype wire
