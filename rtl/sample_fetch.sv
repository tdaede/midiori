`default_nettype none

// Decides when to master the bus and generates fetch addresses

module sample_fetch
  #(parameter LOGDEPTH=4)
  (input wire clk10,
   input wire rst10_n,
   output logic [7:0] fetch_active,
   output logic [7:0] fetch_irq,
   input wire fetch_irq_ack,
   input wire reg_write,
   input wire [2:0] reg_chan,
   input wire [2:0] reg_idx,
   input wire [7:0] fifo_pop,
   input wire start,
   input wire stop,
   input wire biu_addr_ack, // fetch address accepted
   input wire [15:0] biu_data, // also used for register writes
   output wire [23:1] biu_fetch_addr,
   output logic [2:0] biu_fetch_chan, // channel whose data is being fetched
   output logic [1:0] biu_fetch_mask, // U/L valid mask for fetch data
   output logic biu_fetch_first,  // sample is start of new batch
   output logic biu_addr_req, // fetch address is ready for consumption
   // bus arbitration control
   output logic biu_master_req, // fetches required
   input wire biu_master_ack,  // card entered bus master mode
   output logic biu_done_req,   // no more fetches in this batch
   input wire biu_done_ack     // biu leaving master mode
   // no ack needed to leave master mode
   );

  // fetch parameter RAM is split into sections A, B, and W.
  // A and B are for user attack and sustain parameters. W is the work area used
  // once a channel is active.

  // TODO: support B parameters

  // the channel we're currently servicing
  wire [2:0] chan_idx;
  wire [7:0] chan_mask = 8'h1 << chan_idx;

  assign biu_fetch_chan = chan_idx;

  // TODO: same logic for each of these, factor out?

  // current channel's DMA length hit 0 and is now inactive
  logic fetch_active_clr;
  always_ff @(posedge clk10) begin
    if(!rst10_n) begin
      fetch_active <= '0;
    end else begin
      if(start) fetch_active <= fetch_active | biu_data[7:0];
      else if(stop) fetch_active <= fetch_active & ~biu_data[7:0];
      else if(fetch_active_clr) fetch_active <= fetch_active & ~chan_mask;
    end
  end

  // channel is newly active and fetch params should come from A/B instead of W
  logic [7:0] fetch_new;
  // mark that channel has been DMAed from at least once
  logic fetch_new_set, fetch_new_clr;
  always_ff @(posedge clk10) begin
    if(!rst10_n) begin
      fetch_new <= '1;
    end else begin
      if(stop) fetch_new <= fetch_new | biu_data[7:0];
      else if(fetch_new_clr) fetch_new <= fetch_new & ~chan_mask;
      else if(fetch_new_set) fetch_new <= fetch_new | chan_mask;
    end
  end

  // notify CPU that channel parameters have been latched and can be reloaded
  logic fetch_irq_set;
  always_ff @(posedge clk10) begin
    if(!rst10_n) begin
      fetch_irq <= '0;
    end else begin
      if(stop) fetch_irq <= fetch_irq & ~biu_data[7:0];
      else if(fetch_irq_ack) fetch_irq <= '0;
      else if(fetch_irq_set) fetch_irq <= fetch_irq | chan_mask;
    end
  end

  // biu_master_req can change as it pleases. It'll eventually get latched
  // by the BIU when the card is in master mode, at which point biu_master_ack
  // pulses and the fetch state machine starts up. We scan each channel and if
  // it is active, fill it until we are out of credits or it finishes. After
  // we've processed all channels, we assert biu_done_req until it sends
  // biu_done_ack to indicate that knows we're done.

  // a channel is critical when it is more than half empty. Once at least one
  // channel is critical, we request the bus and perform a batch of fetches.
  wire [7:0] critical;

  wire [7:0] full;

  localparam CRED_MAX = 2**LOGDEPTH - 1;
  localparam CRED_HALF = 2**(LOGDEPTH - 1);

  // credit counters
  // TODO: factor out?
  generate
    for(genvar i = 0; i < 8; i++) begin
      logic [LOGDEPTH-1:0] credits;
      wire pop = fifo_pop[i];
      // we waste 1 entry to guarantee channels are never full. This saves
      // flops both here and in the FIFO index registers.
      wire addr_accepted = biu_addr_ack && chan_idx == i;
      assign critical[i] = fetch_active[i] && credits >= CRED_HALF;
      assign full[i] = credits == '0;
      always_ff @(posedge clk10) begin
        if(!rst10_n) begin
          credits <= '1;
        end else begin
          if(stop && biu_data[i]) begin
            // A pop could occur on the same cycle as the CPU tries to clear
            // the FIFO, so we need to ensure the clear takes priority.
            // Must guard against overflow since CDC means clear could arrive
            // late.
            // TODO: direct push for DMAC/CPU mode (Mercury)
            credits <= '1;
          end else begin
            if(addr_accepted && !pop) begin
              credits <= credits - (LOGDEPTH - 1)'(1);
            end else if(!addr_accepted && pop && credits < CRED_MAX) begin
              credits <= credits + (LOGDEPTH - 1)'(1);
            end
          end
        end
      end
    end
  endgenerate

  // current command state
  logic [23:0] fetch_addr;
  logic [23:0] fetch_len;
  // load enable for current command state
  logic param_load;

  assign biu_fetch_addr = fetch_addr[23:1];

  // fetch control state machine
  enum {IDLE,
        SCAN,
        RD_PARAM,
        FETCH,
        WR_PARAM,
        DONE
        } fetch_state, next_fetch_state;

  wire fetch_done = fetch_len == '0;
  wire last_chan = chan_idx == '1;

  logic fetch_param_re, fetch_param_we;

  wire [1:0] param_idx;
  logic param_idx_clr, param_idx_inc;
  counter #(.WIDTH(2))
  param_counter(.clk(clk10),
                .rst_n(rst10_n),
                .clr(param_idx_clr),
                .en(param_idx_inc),
                .q(param_idx));

  logic chan_idx_clr, chan_idx_inc;
  counter #(.WIDTH(3))
  chan_counter(.clk(clk10),
               .rst_n(rst10_n),
               .clr(chan_idx_clr),
               .en(chan_idx_inc),
               .q(chan_idx));

  // indicates if the previous cycle was a parameter read cycle
  wire reloading = fetch_state == RD_PARAM && fetch_new[chan_idx];
  wire just_reloaded;
  dff just_reloaded_dff(.clk(clk10),
                        .rst_n(rst10_n),
                        .en(1'b1),
                        .d(reloading),
                        .q(just_reloaded));

  // ADPCM decoder state needs to reset for every new run of samples. We need
  // to track this information here and send it up to the decoder with the
  // samples data
  logic fetch_first_set, fetch_first_clr;
  dff new_batch_dff(.clk(clk10),
                    .rst_n(rst10_n),
                    .en(fetch_first_set | fetch_first_clr),
                    .d(fetch_first_set & ~fetch_first_clr),
                    .q(biu_fetch_first));

  always_comb begin
    next_fetch_state = fetch_state;
    chan_idx_clr = 1'b0;
    chan_idx_inc = 1'b0;
    param_idx_clr = 1'b0;
    param_idx_inc = 1'b0;
    fetch_param_re = 1'b0;
    fetch_param_we = 1'b0;
    fetch_active_clr = 1'b0;
    fetch_new_set = 1'b0;
    fetch_new_clr = 1'b0;
    fetch_first_set = 1'b0;
    fetch_first_clr = 1'b0;
    fetch_irq_set = 1'b0;
    param_load = 1'b0;
    biu_addr_req = 1'b0;
    biu_master_req = 1'b0;
    biu_done_req = 1'b0;
    case(fetch_state)
      IDLE: begin
        biu_master_req = |critical;
        chan_idx_clr = 1'b1;
        param_idx_clr = 1'b1;
        if(biu_master_ack) begin
          next_fetch_state = SCAN;
        end
      end
      SCAN: begin
        // Ensure the first indicator doesn't spill into later channels if it
        // was set but not cleared (which would happen with a 0-length fetch)
        fetch_first_clr = 1'b1;
        // address of first parameter -> data ready next cycle
        if(fetch_active[chan_idx] && !full[chan_idx]) begin
          next_fetch_state = RD_PARAM;
          fetch_param_re = 1'b1;
          param_idx_inc = 1'b1;
        end else begin
          chan_idx_inc = 1'b1;
          if(last_chan) begin
            next_fetch_state = DONE;
          end
        end
      end
      RD_PARAM: begin
        param_load = 1'b1;
        if(param_idx == 2'h0) begin
          fetch_first_set = fetch_new[chan_idx];
          next_fetch_state = FETCH;
        end else begin
          // we need this to end at 0 so don't increment if transitioning
          param_idx_inc = 1'b1;
          fetch_param_re = 1'b1;
        end
      end
      FETCH: begin
        // clear the new batch indicator as soon as we get a response
        fetch_first_clr = biu_addr_ack;
        // send IRQ if loading from parameter memory
        fetch_irq_set = just_reloaded;
        if(fetch_done) begin
          // if the length hit 0, we need to loop or terminate
          next_fetch_state = SCAN; // will handle case where FIFO full
          // work copy no longer valid
          fetch_new_set = 1'b1;
          // if got here and the new flag is still set, it means we loaded a
          // 0-length parameter and the channel is disabled
          fetch_active_clr = fetch_new[chan_idx];
        end else if(full[chan_idx]) begin
          // If the channel's FIFO is full, we're done for now and need to
          // write back our current state.
          next_fetch_state = WR_PARAM;
          fetch_param_we = 1'b1;
          param_idx_inc = 1'b1;
          // parameters loaded so channel is no longer marked as new
          fetch_new_clr = 1'b1;
        end else begin
          // normal case: address is valid
          biu_addr_req = 1'b1;
        end
      end
      WR_PARAM: begin
        fetch_param_we = 1'b1;
        param_idx_inc = 1'b1;
        if(param_idx == 2'h3) begin
          next_fetch_state = SCAN;
        end
      end
      DONE: begin
        biu_done_req = 1'b1;
        if(biu_done_ack) begin
          next_fetch_state = IDLE;
        end
      end
    endcase
  end

  always_ff @(posedge clk10) begin
    if(!rst10_n) fetch_state <= IDLE;
    else fetch_state <= next_fetch_state;
  end

  wire host_param_we = reg_write;
  // parameter BRAM address generation
  wire [7:0] fetch_waddr = {2'b10, chan_idx, 1'b0, param_idx};
  wire [7:0] host_waddr = {2'b00, reg_chan, reg_idx};
  // TODO: b param support
  wire b_param = 1'b0;
  wire work_param = !fetch_new[chan_idx];
  wire [7:0] param_raddr = {work_param, 1'b0, chan_idx, b_param, param_idx};
  wire [7:0] param_waddr = host_param_we ? host_waddr : fetch_waddr;

  // parameter BRAM write data selection
  logic [15:0] param_wdata;
  // Icarus WA: doesn't handle always_comb properly
  always @(*) begin
    casez({host_param_we, param_idx})
      3'b0_00: param_wdata = {8'd0, fetch_addr[23:16]};
      3'b0_01: param_wdata = fetch_addr[15:0];
      3'b0_10: param_wdata = {8'd0, fetch_len[23:16]};
      3'b0_11: param_wdata = fetch_len[15:0];
      3'b1_??: param_wdata = biu_data;
    endcase
  end

  // Timing note:
  // This signal is relatively expensive to compute and will drive both a byte
  // enable and the length adjustment computation. The former is cheap and
  // needs to be ready immediately, while the latter is expensive but can be
  // delayed a cycle since it will take the BIU at least a cycle to respond
  // with an ACK. If the BIU ACK behavior changes, we will need to reconsider
  // this.
  wire len1 = fetch_len == 24'd1;
  wire len1p1;
  dff len1p1_dff(.clk(clk10), .rst_n(rst10_n), .en(1'b1), .d(len1), .q(len1p1));

  // We usually want to subtract a whole word of length, but only subtract
  // a byte if we're on an odd address or there is just one byte left.
  wire [1:0] len_sub = (fetch_addr[0] || len1p1) ? 2'd1 : 2'd2;

  wire [23:0] next_len = fetch_len - {22'd0, len_sub};
  // for odd start address, first fetch wll always clear address LSB
  // do not care about last address as we don't write that back anyway
  wire [23:0] next_addr = {(fetch_addr[23:1] + 23'd1), 1'b0};

  // expose relevant bits of address logic as mask control
  // drop high byte for fetch from odd address
  assign biu_fetch_mask[1] = !fetch_addr[0];
  // drop low byte for length 1 fetch from even address
  assign biu_fetch_mask[0] = !(fetch_addr[0] && len1);

  // param reg control
  wire [15:0] param_rdata;
  always_ff @(posedge clk10) begin
    if(!rst10_n) begin
      fetch_addr <= '0;
      fetch_len <= '0;
    end else begin
      if(param_load) begin
        // 1-cycle behind read address
        case(param_idx)
          2'h1: fetch_addr[23:16] <= param_rdata[7:0];
          2'h2: fetch_addr[15:0] <= param_rdata[15:0];
          2'h3: fetch_len[23:16] <= param_rdata[7:0];
          2'h0: fetch_len[15:0] <= param_rdata[15:0];
        endcase
      end
      if(biu_addr_ack) begin
        fetch_addr <= next_addr;
        fetch_len <= next_len;
      end
    end
  end

  wire param_we = host_param_we | fetch_param_we;
  wire param_re = fetch_param_re;
  ram256x16 fetch_ram(.rclk(clk10),
                      .re(param_re),
                      .raddr(param_raddr),
                      .rdata(param_rdata),
                      .wclk(clk10),
                      .we(param_we),
                      .waddr(param_waddr),
                      .wdata(param_wdata));
endmodule

`default_nettype wire
