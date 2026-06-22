`default_nettype none

module sample_fetch
  #(parameter LOGDEPTH=4)
  (input wire clk10,
   input wire clk24,
   input wire rst_n,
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
  logic [15:0] len_remaining;

  // when the count reaches 0, the command is done
  assign cmd_done == !len_remaining;
  assign biu_addr_vld = !cmd_done;

  wire fifo_full, fifo_empty;
  wire [15:0] fifo_q;
  // TODO: current CDC is goofy (though safe)
  // the FIFO is fully synchronous and we just CDC the req/ack signals
  fifo #(.LOGDEPTH(LOGDEPTH), .WIDTH(16))
  fifo (.clk(clk10), .rst_n(rst_n),
        .full(fifo_full), .empty(fifo_empty),
        .we(biu_data_vld), .re(sam_en),
        .d(biu_data), .q(fifo_q));

  sync #(.N(2), .WIDTH(16))
  fifo_q_sync(.clk(clk24),
              .d(fifo_q),
              .q(fifo_q24));
  // deliberately one stage longer than the above, see note below
  sync #(.N(3))
  fifo_vld_sync(.clk(clk24),
                .d(!fifo_empty),
                .q(fifo_q_vld24));

  logic [15:0] audio_buf;
  always @(posedge clk) begin
    if(!rst_n) begin
      audio_buf <= '0;
    end else begin
      // This is not a single-cycle pulse in clk24 domain, but that's okay;
      // the audio rate is relatively slow and we know the data is stable by
      // now. The i2s_tx will sample this for exactly one clk24.
      if(fifo_q_vld24) audio_buf <= fifo_q24;
    end
  end

  // TODO: anything other than 16-bit mono
  assign audio_l = {audio_buf, {16{audio_buf[0]}}};
  assign audio_r = {audio_buf, {16{audio_buf[0]}}};

  // logic runs in clk10 since it doesn't need to be fast and minimizes CDC
  always @(posedge clk10) begin
    if(!rst_n) begin
      // clearing addr not strictly necessary, but good hygiene
      fetch_addr <= '0;
      fetch_len <= '0;
    end else begin
      if(!cmd_done) begin
        // check if BIU accepted our fetch request
        if(biu_ack) begin
          fetch_addr <= fetch_addr + 23'd1;
          fetch_len <= len_remaining - 16'd1;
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
