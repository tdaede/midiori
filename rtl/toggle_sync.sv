`default_nettype none

// TODO: should not need reset but simulation workarounds not happy
module toggle_sync(input wire clksrc,
                   input wire clkdst,
                   input wire rstsrc_n,
                   input wire d,
                   output logic q);
  logic a;
  logic b, c;

  always @(posedge clksrc) begin
    if(!rstsrc_n) begin
      a <= '0;
    end else begin
      a <= a ^ d;
    end
  end
  sync #(.N(2)) sync(.clk(clkdst), .d(a), .q(b));
  always@(posedge clkdst) c <= b;
  assign q = b ^ c;
endmodule

`default_nettype wire
