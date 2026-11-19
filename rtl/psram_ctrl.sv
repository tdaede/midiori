`default_nettype none

module psram_ctrl(input wire          clk10,
                  input wire          rst10_n,
                  input wire [1:0]    dip,
                  input wire [23:1]   ab,
                  input wire          as_n,
                  input wire          lds_n,
                  input wire          uds_n,
                  input wire          rw,
                  output wire [22:21] ram_a,
                  output wire         ram_oe_n,
                  output wire         ram_ce_n,
                  output wire         ram_dtack,
                  output wire         ramsel);

  wire h2mb = |ab[23:21];
  wire h4mb = |ab[23:22];
  wire h8mb = ab[23];
  wire l10mb = ab[23:21] < 3'b101;
  wire l12mb = ab[23:21] < 3'b110;

  // If we want to get cute, we could make the region always start at 0, but why
  // bother?
  // TODO: axe these pins?
  assign ram_a[22:21] = ab[22:21];

  logic ramhit;
  always_comb begin
    case(dip)
      2'b00: ramhit = '0;
      2'b01: ramhit = h2mb & l10mb;
      2'b10: ramhit = h4mb & l12mb;
      2'b11: ramhit = h8mb & l12mb;
    endcase
  end

  // must inhibit chip enable after first write cycle to ensure proper data
  // latching
  logic ce_inhib;
  always_ff @(posedge clk10) begin
    if(~rst10_n) begin
      ce_inhib <= 1'b0;
    end else begin
      if(ramsel & ~rw & ~(lds_n & uds_n)) ce_inhib <= 1'b1;
      if(as_n) ce_inhib <= 1'b0;
    end
  end

  assign ramsel = ~as_n & ramhit;
  assign ram_ce_n = ~ramsel | ce_inhib;
  assign ram_oe_n = ~(ramsel & rw);

  dff ram_dtack_dff(.clk(clk10),
                    .rst_n(rst10_n),
                    .en(1'b1),
                    .d(ramsel),
                    .q(ram_dtack));
endmodule

`default_nettype wire
