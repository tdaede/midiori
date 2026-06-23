`default_nettype none

module sample_timer
  #(parameter WIDTH=16)
  (input wire clk,
   input wire rst_n,
   input wire en,
   input wire [WIDTH-1:0] period,
   output logic pulse);
  logic [WIDTH-1:0] count;
  // up counter instead of down count means instant response if period changes
  // mid cycle
  assign pulse = count >= period;
  always @(posedge rst_n) begin
    if(!rst_n) begin
      count <= '0;
    end else if(en) begin
      count <= (pulse) ? '0 : count + WIDTH'(1);
    end
  end
endmodule

`default_nettype wire
