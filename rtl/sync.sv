`default_nettype none


// N-stage synchronizer
(* keep="true" *)
module sync #(parameter N=2, WIDTH=1)
  (input wire clk,
   input wire [WIDTH-1:0] d,
   output logic [WIDTH-1:0] q);
  logic [N-1:0][WIDTH-1:0] b;
  assign q = b[N-1];
  always_ff @(posedge clk) begin
    b[0] <= d;
    for(int i = 1; i < N; i++) begin
      b[i] <= b[i-1];
    end
  end
endmodule

`default_nettype wire
