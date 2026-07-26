`default_nettype none

module ram256x16(input wire rclk,
                 input wire re,
                 input wire [7:0] raddr,
                 output logic [15:0] rdata,
                 input wire wclk,
                 input wire we,
                 input wire [7:0] waddr,
                 input wire [15:0] wdata);

  (* ram_style = "block" *)
  logic [15:0] mem [256];

  // simulation initialization
  initial begin
    for(int i = 0; i < 256; i++) mem[i] = '0;
  end

  always_ff @(posedge rclk) begin
    if(re) rdata <= mem[raddr];
  end

  always_ff @(posedge wclk) begin
    if(we) mem[waddr] <= wdata;
  end
endmodule

`default_nettype wire
