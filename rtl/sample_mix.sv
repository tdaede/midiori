`default_nettype none

// multiply 16-bit signed sample by 8-bit unsigned volume (with 9th bit
// for no attenuation) and accumulate into sample buffer.
module sample_mix(input wire clk,
                  input wire rst_n,
                  input wire clr,
                  input wire start,
                  input wire [15:0] sample_in,
                  input wire [8:0] volume,
                  output wire [15:0] sample_out,
                  output wire done);
  logic [23:0] acc;
  logic [15:0] mix;
  logic [7:0] vs;
  logic [3:0] seq;
  wire [16:0] sum = {acc[23], acc[23:8]} + {mix[15], mix[15:0]};
  wire [23:0] ext = {{8{sample_in[15]}}, sample_in};
  assign sample_out = mix;
  assign done = seq[3];
  always_ff @(posedge clk) begin
    if(~rst_n) begin
      seq <= '1;
      mix <= '0;
    end else begin
      if(clr) begin
        mix <= '0;
      end
      if(start) begin
        seq <= 4'd8;
        vs <= volume[7:0];
        acc <= volume[8] ? ext : '0;
      end
      if(seq <= 4'h8) begin
        seq <= seq - 4'h1;
        acc <= {acc[22:0], 1'b0} + (vs[7] ? ext : '0);
        vs <= {vs[7:1], 1'b0};
        if(seq == 4'h0) begin
          case(sum[16:15])
            2'b00, 2'b11: mix <= sum[15:0];
            2'b10: mix <= 16'h8000;
            2'b01: mix <= 16'h7FFF;
          endcase
        end
      end
    end
  end
endmodule

`default_nettype wire
