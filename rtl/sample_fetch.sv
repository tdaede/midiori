`default_nettype none

module sample_fetch
  #(parameter LOGDEPTH=4)
  (input wire clk10,
   input wire rst10_n,
   input wire [23:1] cmd_addr,
   input wire [22:0] cmd_len,
   input wire cmd_clr,
   input wire cmd_vld,
   input wire biu_ack,
   input wire [15:0] biu_data,
   input wire biu_data_vld,
   input wire [2:0] popped_idx,
   input wire popped,
   output wire [23:1] biu_fetch_addr,
   output wire biu_addr_vld,
   output wire biu_critical,
   output wire fetch_done);

  // current command state
  logic [23:1] fetch_addr;
  logic [22:0] fetch_len;

  assign biu_fetch_addr = fetch_addr;

  logic [LOGDEPTH-1:0] credits;
  wire cmd_clr_vld = cmd_vld & cmd_clr;

  localparam CRED_MAX = 2**LOGDEPTH - 1;
  localparam CRED_HALF = 2**(LOGDEPTH - 1);
  always @(posedge clk10) begin
`ifdef ASSERTIONS
    assert(!tb.exreset_n || !(biu_ack || biu_addr_vld) || credits != 0)
      else $fatal;
`endif
    if(!rst10_n) begin
      credits <= CRED_MAX;
    end else begin
      if(cmd_clr_vld) begin
        // A pop could occur on the same cycle as the CPU tries to clear
        // the FIFO, so we need to ensure the clear takes priority.
        // A push cannot appear during a clear because the CPU is off the
        // bus during BIU activity.
        credits <= CRED_MAX;
      end else begin
        if(biu_ack && !popped && credits != 0) begin
          credits <= credits - LOGDEPTH'(1);
        end else if(!biu_ack && popped && credits < CRED_MAX) begin
          // must guard against credit overflow as clear takes a bit to
          // propagate due to CDC
          credits <= credits + LOGDEPTH'(1);
        end
      end
    end
  end

  assign fetch_done = ~|fetch_len;
  assign biu_addr_vld = |fetch_len & |credits;
  // alert the BIU that we are halfway through our sample buffer
  assign biu_critical = |fetch_len && credits >= CRED_HALF;

  always @(posedge clk10) begin
    if(!rst10_n) begin
      // clearing addr not strictly necessary, but good hygiene
      fetch_addr <= '0;
      fetch_len <= '0;
    end else begin
      if(cmd_vld) begin
        if(cmd_clr) begin
          fetch_len <= '0;
        end else begin
          fetch_addr <= cmd_addr;
          fetch_len <= cmd_len;
        end
      end else if(biu_ack) begin
        // check if BIU accepted our fetch request
        // this cannot happen when a clear is issued since only one device may
        // own the bus at any given time.
        fetch_addr <= fetch_addr + 23'd1;
        fetch_len <= fetch_len - 22'd1;
      end
    end
  end
endmodule

`default_nettype wire
