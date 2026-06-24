`default_nettype none

module sample_fetch
  #(parameter LOGDEPTH=4)
  (input wire clk10,
   input wire clk24,
   input wire rst10_n,
   input wire rst24_n,
   input wire [23:1] cmd_addr,
   input wire [15:0] cmd_len,
   input wire cmd_vld,
   input wire biu_ack,
   input wire [15:0] biu_data,
   input wire biu_data_vld,
   output wire [31:0] audio_l,
   output wire [31:0] audio_r,
   output wire [23:1] biu_fetch_addr,
   output wire biu_addr_vld,
   output wire cmd_done);

  // current command state
  logic [23:1] fetch_addr;
  logic [15:0] fetch_len;

  assign biu_fetch_addr = fetch_addr;

  // TODO: move to ports
  localparam bit [15:0] RATE_16KHZ = 24576000/16000;
  wire sam_en10, sam_en24;

  // sample update rate
  sample_timer #(.WIDTH(16))
  sample_timer(.clk(clk24),
               .rst_n(rst24_n),
               .en(1'b1), // TODO: maybe stop fetching on empty? IDK
               .period(RATE_16KHZ),
               .pulse(sam_en24));
  // syncronize the sample enable pulse
  toggle_sync timer_sync(.clksrc(clk24),
                         .clkdst(clk10),
                         .rstsrc_n(rst24_n),
                         .d(sam_en24),
                         .q(sam_en10));


  // TODO: hack, FIFO should use a watermark
  wire fifo_full, fifo_empty;
  logic [LOGDEPTH-1:0] credits;
  wire sample_popped = sam_en10 & !fifo_empty;
  always @(posedge clk10) begin
    if(!rst10_n) begin
      credits <= 2**(LOGDEPTH-1);
    end else begin
      if(biu_ack && !sample_popped) begin
        credits <= credits - LOGDEPTH'(1);
      end else if(!biu_ack && sample_popped) begin
        credits <= credits + LOGDEPTH'(1);
      end
    end
  end
  

  // when the count reaches 0, the command is done
  assign cmd_done = !fetch_len;
  assign biu_addr_vld = !cmd_done && credits;

  wire [15:0] fifo_q;
  // TODO: current CDC is goofy (though safe)
  // the FIFO is fully synchronous and we just CDC the req/ack signals
  // Given the slow rate at which samples are drained from the FIFO and lack
  // of cycle-level latency requirements, this may actually end up preferrable
  // to using a real async FIFO. Keeping all the counters in one clock domain
  // makes reasoning about them simpler.
  fifo #(.LOGDEPTH(LOGDEPTH), .WIDTH(16))
  fifo (.clk(clk10), .rst_n(rst10_n),
        .full(fifo_full), .empty(fifo_empty),
        .we(biu_data_vld), .re(sam_en10),
        .d(biu_data), .q(fifo_q));

  // syncronize the valid signal so we only latch valid samples
  // We use a 3-stage syncrhonizer to allow a cycle for the sample to
  // latch in the FIFO output
  wire fifo_q_vld24;
  sync #(.N(3))
  fifo_vld_sync(.clk(clk24),
                .d(sam_en10),
                .q(fifo_q_vld24));

  logic [15:0] audio_buf;
  always @(posedge clk24) begin
    if(!rst24_n) begin
      audio_buf <= '0;
    end else begin
      if(fifo_q_vld24) audio_buf <= fifo_q;
    end
  end

  // TODO: anything other than 16-bit mono
  assign audio_l = {audio_buf, {16{audio_buf[0]}}};
  assign audio_r = {audio_buf, {16{audio_buf[0]}}};

  // logic runs in clk10 since it doesn't need to be fast and minimizes CDC
  always @(posedge clk10) begin
    if(!rst10_n) begin
      // clearing addr not strictly necessary, but good hygiene
      fetch_addr <= '0;
      fetch_len <= '0;
    end else begin
      if(!cmd_done) begin
        // check if BIU accepted our fetch request
        if(biu_ack) begin
          fetch_addr <= fetch_addr + 23'd1;
          fetch_len <= fetch_len - 16'd1;
        end
      end else begin
        // TODO: allow an in-flight command to be aborted for a new one
        if(cmd_vld) begin
          fetch_addr <= cmd_addr;
          fetch_len <= cmd_len;
        end
      end
    end
  end

endmodule

`default_nettype wire
