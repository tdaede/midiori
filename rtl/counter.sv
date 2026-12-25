`default_nettype none

module counter #(parameter WIDTH=8, CLR_VAL=0)
  (input wire clk,
   input wire rst_n,
   input wire clr,
   input wire en,
   output wire [WIDTH-1:0] q);

  dff #(.WIDTH(WIDTH), .RST_VAL(CLR_VAL))
  count_dff(.clk,
            .rst_n,
            .en(clr | en),
            .d(clr ? WIDTH'(CLR_VAL) : (q + WIDTH'(1))),
            .q);
endmodule

`default_nettype wire
