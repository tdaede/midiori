// synchronously-resettable counter with clock enable
// clock enable is ignore for reset
module midi_counter
  #(parameter WIDTH = 8,
    parameter logic [WIDTH-1:0] RST_VAL = '0)
  (input wire               clk,
   input wire               rst_n,
   input wire               clk_en,
   input wire               reload,
   input wire               count,
   input wire               down,
   input wire [WIDTH-1:0]   reload_val,
   output logic [WIDTH-1:0] count_val);

  always @(posedge clk) begin
    if(!rst_n) begin
      count_val <= RST_VAL;
    end else if(clk_en) begin
      if(reload) begin
        count_val <= reload_val;
      end else if(count) begin
        count_val <= down ? (count_val - WIDTH'(1)) : (count_val + WIDTH'(1));
      end
    end
  end
endmodule
