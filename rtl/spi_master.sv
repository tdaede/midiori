`default_nettype none

module spi_master(input wire clk10,
                  input wire rst10_n,
                  // register interface
                  input wire we,
                  input wire [15:0] wdata,
                  output wire [15:0] rdata,
                  // SPI
                  output wire sck,
                  output wire ss,
                  output wire si,
                  input wire so);

  logic [7:0] sr;
  logic [3:0] count;
  logic prev_we;
  logic cs;
  logic dout;

  assign si = dout;
  assign sck = count[0];
  assign ss = cs;

  wire active = |count;
  assign rdata = {active, cs, 6'h00, sr};

  always_ff @(posedge clk10) begin
    if(!rst10_n) begin
      prev_we <= '0;
      count <= '0;
      cs <= 1'b1;
    end else begin
      if(we) begin
        // sr[7] technically does not need to be initialized
        sr <= wdata[7:0];
        cs <= wdata[14];
        dout <= wdata[7];
      end
      // update output on negedge
      // do not care about first cycle case because we already updated on write
      if(sck) begin
        dout <= sr[7];
      end
      if(active || (prev_we && ~cs)) begin
        count <= count - 4'h1;
        // latch input and shift on posedge
        if(~sck) begin
          sr <= {sr[6:0], so};
        end
      end
      prev_we <= we;
    end
  end
endmodule

`default_nettype wire
