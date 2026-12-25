`default_nettype none

module ram256x16(input wire rclk,
                 input wire re,
                 input wire [7:0] raddr,
                 output logic [15:0] rdata,
                 input wire wclk,
                 input wire we,
                 input wire [7:0] waddr,
                 input wire [15:0] wdata);

  // adding the explicit case for r/w collision saves some area, but
  // not as much as adding the attribute. It's unclear why, we follow the
  // Yosys manual.
  (* ram_style = "block" *)
  (* no_rw_check *)
  logic [15:0] mem [256];

  // simulation initialization
  initial begin
    for(int i = 0; i < 256; i++) mem[i] = '0;
  end

  always_ff @(posedge rclk) begin
    if(we) mem[waddr] <= wdata;
    if(re) rdata <= mem[raddr];
    if(we && re && raddr == waddr) rdata <= 'x;
  end
endmodule

`default_nettype wire
