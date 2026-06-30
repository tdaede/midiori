`default_nettype none

module dff #(parameter WIDTH=1, RST_VAL=0)
  (input wire clk,
   input wire rst_n,
   input wire en,
   input wire [WIDTH-1:0] d,
   output logic [WIDTH-1:0] q);
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      q <= RST_VAL;
    end else if(en) begin
      q <= d;
    end
  end
endmodule

`default_nettype wire
