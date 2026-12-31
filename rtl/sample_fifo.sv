`default_nettype none

`include "commands.svh"

// sample FIFO and associated control logic + CDC
module sample_fifo
  #(parameter LOGDEPTH = 4)
  (input wire clk10,
   input wire rst10_n,
   input wire clk24,
   input wire rst24_n,
   input wire cmd_vld,
   input wire [2:0] cmd_enc,
   input wire [15:0] cmd_data,
   input wire [1:0] cmd_mask, // only used for push
   input wire cmd_first,      // only used for push
   input wire [2:0] cmd_chan, // only used for push and step
   output wire cmd_rdy,
   output wire [15:0] audio_l,
   output wire [15:0] audio_r,
   output wire [2:0] popped_idx,
   output wire popped);

  // TODO: is 3 cycles too slow for an OCed system?
  wire cmd_vld_early24;
  toggle_sync cmd_vld_sync(.clksrc(clk10),
                           .clkdst(clk24),
                           .rstsrc_n(rst10_n),
                           .d(cmd_vld),
                           .q(cmd_vld_early24));

  // this flop serves 2 purposes:
  // 1: give the command parameters a cycle to latch
  // 2: act as a pending bit since the channel output logic may not immediately
  //    service the command
  // BIU must ensure that the last command was ACKed before it sends another
  wire cmd_pend24;
  wire cmd_ack24;
  dff cmd_pend_ff(.clk(clk24),
                  .rst_n(rst24_n),
                  .en(cmd_vld_early24 | cmd_ack24),
                  .d(cmd_vld_early24 & ~cmd_ack24),
                  .q(cmd_pend24));

  // latch the command encoding, it's used for control and we need it
  // synchronous at 24MHz
  wire [2:0] cmd_enc24;
  dff #(3) cmd24_ff(.clk(clk24),
                    .rst_n(rst24_n),
                    .en(cmd_vld_early24),
                    .d(cmd_enc),
                    .q(cmd_enc24));

  // decode the commands for later convenience
  // CMD_PLAY is ignored but we still need to ACK it
  wire cmd_push24 = cmd_pend24 && cmd_enc24 == `CMD_PUSH;
  wire cmd_stop24 = cmd_pend24 && cmd_enc24 == `CMD_STOP;
  wire cmd_play24 = cmd_pend24 && cmd_enc24 == `CMD_PLAY;
  wire cmd_step24 = cmd_pend24 && cmd_enc24 == `CMD_STEP;
  wire cmd_form24 = cmd_pend24 && cmd_enc24 == `CMD_FORM;
  wire cmd_voll24 = cmd_pend24 && cmd_enc24 == `CMD_VOLL;
  wire cmd_volr24 = cmd_pend24 && cmd_enc24 == `CMD_VOLR;

  // same note as above but for command channel index
  wire [2:0] cmd_chan24;
  dff #(3)
  chan24_ff(.clk(clk24),
            .rst_n(rst24_n),
            .en(cmd_vld_early24),
            .d(cmd_chan),
            .q(cmd_chan24));

  // and the data itself
  // TODO: this is used for control in a few cases so it needs to be latched
  // It would be cool if we could get rid of the flops in the BIU to save LCs
  wire [15:0] cmd_data24;
  dff #(16)
  data24_ff(.clk(clk24),
            .rst_n(rst24_n),
            .en(cmd_vld_early24),
            .d(cmd_data),
            .q(cmd_data24));

  // need the sideband info too... just pack 'em all in one flop, it won't hurt
  wire [1:0] cmd_mask24;
  wire cmd_first24;
  dff #(3)
  side24_ff(.clk(clk24),
            .rst_n(rst24_n),
            .en(cmd_vld_early24),
            .d({cmd_first, cmd_mask}),
            .q({cmd_first24, cmd_mask24}));

  // Return status to BIU. It's okay if this takes a few cycles since we're
  // faster than the BIU can accept another command.
  // TODO: this is dumb, we should just stick the status bit in 10MHz land
  sync status_sync(.clk(clk10),
                   .d(~cmd_pend24),
                   .q(cmd_rdy));

  // round-robin all 8 channels
  // at 24MHz, our 48KHz output gives 512 cycles per sample, so 512/8->64 cycles
  // per channel
  logic [8:0] slot_count;
  dff #(9) slot_count_dff(.clk(clk24),
                          .rst_n(rst24_n),
                          .en(1'b1),
                          .d(slot_count + 9'd1),
                          .q(slot_count));

  // divide slot count into channel number and processing phase
  wire [2:0] slot_chan = slot_count[8:6];
  wire [5:0] slot_phase = slot_count[5:0];

  // control vectors
  // easier to debug when everything is in a vector vs single signal in generate
  wire [7:0] period_update_vec;
  logic [7:0] sam_en;
  wire [7:0][1:0] lane; // need 4 lanes per word for ADPCM
  wire [7:0] fifo_pop;
  wire [7:0] fifo_push;
  wire [7:0] fifo_clr;
  wire [7:0] fifo_empty;
  wire [15:0] fifo_q;
  wire [7:0][3:0] rd_index;
  wire [7:0][3:0] wr_index;

  assign fifo_push = {8{cmd_push24}} & (8'd1 << cmd_chan24);

  // FIFO backing RAM shared by all 8 channels
  // the read enable is there to prevent the potential for an address conflict,
  // which is only possible when the FIFO is empty
  wire sample_read;
  wire fifo_re = sample_read & ~fifo_empty[slot_chan];
  ram256x16 fifo_ram(.rclk(clk24),
                     .re(fifo_re),
                     .raddr({1'b0, slot_chan, rd_index[slot_chan]}),
                     .rdata(fifo_q),
                     .wclk(clk24),
                     .we(cmd_push24),
                     .waddr({1'b0, cmd_chan24, wr_index[cmd_chan24]}),
                     .wdata(cmd_data24));
  // We need a few extra bits to encode the valid mask for each word.
  // There is probably a smarter way to do this but we have so much BRAM.
  // If only Lattice gave us a few extra bits in the BRAM...
  wire [15:0] side_rdata;
  wire [15:0] side_wdata = {13'd0, cmd_first24, cmd_mask24};
  wire [1:0] byte_mask = side_rdata[1:0];
  wire fetch_first = side_rdata[2];
  ram256x16 side_ram(.rclk(clk24),
                     .re(fifo_re),
                     .raddr({1'b0, slot_chan, rd_index[slot_chan]}),
                     .rdata(side_rdata),
                     .wclk(clk24),
                     .we(cmd_push24),
                     .waddr({1'b0, cmd_chan24, wr_index[cmd_chan24]}),
                     .wdata(side_wdata));


  wire empty_read;
  // latch empty status so we know if we actually got anything
  dff empty_dff(.clk(clk24),
                .rst_n(rst24_n),
                .en(sample_read),
                .d(fifo_empty[slot_chan]),
                .q(empty_read));


  wire [7:0] chan_stop = cmd_stop24 ? cmd_data24[7:0] : '0;

  // stopping a channel immediately drains its FIFO
  assign fifo_clr = chan_stop;

  // channel wants to advance the sample pointers (FIFO and/or lane)
  wire sample_advance;

  // storage needs per-channel write enable so we want a flop array
  wire [7:0] chan_mask = 8'h1 << slot_chan;
  wire [7:0] chan_req = sample_advance ? chan_mask : '0;
  wire solo = ^byte_mask;

  // With changes to the sequencing of the output stage, it should be possible
  // to store this in a BRAM and avoid the per-channel flops
  // 0=signed 8-bit PCM
  // 1=signed 16-bit PCM
  // 2=unsigned 8-bit PCM (WAV playback)
  // 3=OKI ADPCM
  wire [7:0] fmt_adpcm;
  wire [7:0] fmt_8bit;
  wire [7:0] fmt_16bit;
  wire [7:0] fmt_unsigned;
  generate
    for(genvar i = 0; i < 8; i++) begin
      wire [1:0] fmt;
      wire fmt_en = cmd_form24 && cmd_chan24 == i;
      dff #(2) fmt_dff(.clk(clk24),
                       .rst_n(rst24_n),
                       .en(fmt_en),
                       .d(cmd_data24[1:0]),
                       .q(fmt));
      assign fmt_adpcm[i] = fmt == 2'd3;
      assign fmt_8bit[i] = ~fmt[0];
      assign fmt_16bit[i] = fmt == 2'd1;
      assign fmt_unsigned[i] = fmt == 2'd2;
    end
  endgenerate

  logic [1:0] max_lane;
  always_comb begin
    if(fmt_16bit[slot_chan]) begin
      max_lane = 2'd0;
    end else if(fmt_8bit[slot_chan]) begin
      max_lane = (solo) ? 2'd0 : 2'd1;
    end else begin // ADPCM
      max_lane = (solo) ? 2'd1 : 2'd3;
    end
  end

  // need to buffer the current lane as a clear could come in between sample
  // read and use
  wire [1:0] cur_lane;
  dff #(2) cur_lane_dff(.clk(clk24),
                        .rst_n(rst24_n),
                        .en(sample_read),
                        .d(lane[slot_chan]),
                        .q(cur_lane));

  wire last_lane = cur_lane == max_lane;

  // Indicates we are attempting to advance the sample index after successfully
  // reading a word. This prevents us from toggling until we're actually getting
  // valid sample data out of the FIFO.
  generate
    for(genvar i = 0; i < 8; i++) begin
      wire lane_update = fifo_clr[i] || (slot_chan == i && sample_advance);
      // fifo_clr always resets lane, else we move to next
      logic [1:0] next_lane;
      always @(*) begin
        if(fifo_clr[i]) begin
          next_lane = '0;
        end else if(lane[i] == max_lane) begin
          // in this case, we can assume we're the current channel as the
          // enable signal is predicated on this
          next_lane = '0;
        end else begin
          next_lane = lane[i] + 2'd1;
        end
      end

      dff #(2) lane_dff(.clk(clk24),
                        .rst_n(rst24_n),
                        .en(lane_update),
                        .d(next_lane),
                        .q(lane[i]));
    end
  endgenerate

  // Pop from the FIFO if we consumed the last sample from the current word.
  // Disabled channels are empty so no need to separately handle that case.
  wire [7:0] pop_req = chan_req & {8{last_lane}};
  wire any_pop_req = |pop_req;
  assign fifo_pop = pop_req & ~fifo_empty;
  generate
    for(genvar i = 0; i < 8; i++) begin
      fifo_ctrl #(.LOGDEPTH(LOGDEPTH))
      fifo_ctrl (.clk(clk24),
                 .rst_n(rst24_n),
                 .rd_idx(rd_index[i]),
                 .wr_idx(wr_index[i]),
                 .empty(fifo_empty[i]),
                 .push(fifo_push[i]),
                 .pop(fifo_pop[i]),
                 .clr(fifo_clr[i]));
    end
  endgenerate

  // need to track whether or not we've seen a sample before so we can track the
  // posedge of the fetch_first flag

  wire no_sample_advance;   // assigned in timing section
  wire [7:0] new_word;
  wire [7:0] new_word_set = fifo_pop | fifo_clr;
  wire [7:0] new_word_clr = no_sample_advance ? chan_mask : '0;
  wire [7:0] new_word_en = new_word_set | new_word_clr;
  wire [7:0] new_word_d = new_word_set & ~new_word_clr;
  generate
    for(genvar i = 0; i < 8; i++) begin
      dff new_word_dff(.clk(clk24),
                       .rst_n(rst24_n),
                       .en(new_word_en[i]),
                       .d(new_word_d[i]),
                       .q(new_word[i]));
    end
  endgenerate

  // Pop fires after sample read so we want to latch this when actually reading
  // the sample from the BRAM instead of when we latch the sample.
  // If the FIFO is empty, we don't want to indicate that a new sample has
  // been fetched.
  wire chan_new_word;
  dff chan_new_word_dff(.clk(clk24),
                        .rst_n(rst24_n),
                        .en(sample_read),
                        .d(new_word[slot_chan] && !fifo_empty[slot_chan]),
                        .q(chan_new_word));
  // When asserted, the sample playback system is seeing the start of a group
  // of samples. This is necessary for resetting ADPCM state.
  wire sample_is_new = chan_new_word & fetch_first;

  // tell the BIU that we popped
  wire popped_early;
  toggle_sync popped_sync(.clksrc(clk24),
                          .clkdst(clk10),
                          .rstsrc_n(rst24_n),
                          .d(any_pop_req),
                          .q(popped_early));
  dff popped_ff(.clk(clk10),
                .rst_n(rst10_n),
                .en(1'b1),
                .d(popped_early),
                .q(popped));
  dff #(3) popped_idx_ff(.clk(clk10),
                         .rst_n(rst10_n),
                         .en(popped_early),
                         .d(slot_chan),
                         .q(popped_idx));

  // select the output data
  // start by selecting byte lane for 8bit and ADPCM formats
  logic low_sel;
  always @(*) begin
    if(solo) begin
      low_sel = byte_mask[0];
    end else if(fmt_8bit[slot_chan]) begin
      low_sel = cur_lane[0];
    end else begin
      // don't care if 16-bit, assume ADPCM
      low_sel = cur_lane[1];
    end
  end

  wire [7:0] sam8b = low_sel ? fifo_q[7:0] : fifo_q[15:8];
  wire [7:0] sam8b_sgn = {(fmt_unsigned[slot_chan] ^ sam8b[7]), sam8b[6:0]};
  wire [15:0] sample_raw = fmt_16bit[slot_chan] ? {fifo_q[13:0], 2'h0} :
              {sam8b_sgn, 8'h00};

  wire sample_capture;
  wire adpcm_done;
  wire need_adpcm_decode = fmt_adpcm[slot_chan] && !empty_read;
  wire sample_dff_en = need_adpcm_decode ? adpcm_done : sample_capture;

  // decode ADPCM samples. These will end up back in the sample buffer.
  wire [3:0] adpcm_nybble = cur_lane[0] ? sam8b[7:4] : sam8b[3:0];
  wire decode_start = sample_capture & need_adpcm_decode;
  wire [11:0] adpcm_word;
  adpcm_decoder adpcm_decoder(.clk24,
                              .rst24_n,
                              .chan_idx(slot_chan),
                              .nybble(adpcm_nybble),
                              .clear(sample_is_new),
                              .start(decode_start),
                              .tag(cur_lane[0]),
                              .audio(adpcm_word),
                              .valid(adpcm_done),
                              .idle());
  wire [15:0] adpcm_ext = {adpcm_word[11], adpcm_word, 3'h0};
  wire [15:0] sample_unlatched = empty_read ? '0 :
              fmt_adpcm[slot_chan] ? adpcm_ext : sample_raw;

  wire [15:0] sample;
  dff #(16) sample_dff(.clk(clk24),
                       .rst_n(rst24_n),
                       .en(sample_dff_en),
                       .d(sample_unlatched),
                       .q(sample));

  // host can write to parameter RAM
  // First 4 cycles are needed for internal functions so we wait until after.
  // The first cycle does not perform a write, but blocking it avoids the
  // chance of a read address collision.
  wire param_write_cmd = cmd_step24 | cmd_voll24 | cmd_volr24;
  wire host_write_en = param_write_cmd && slot_phase >= 6'd4;
  wire count_write_en = slot_phase == 6'd2;
  wire param_we = host_write_en | count_write_en;

  // TODO: enum + case?
  // 1 cycle in clk24
  assign cmd_ack24 = ((cmd_step24 & host_write_en) |
                      (cmd_voll24 & host_write_en) |
                      (cmd_volr24 & host_write_en) |
                      cmd_push24 |
                      cmd_stop24 |
                      cmd_play24 | // ignored, just ACK it
                      cmd_form24);

  wire [15:0] param_writeback;
  wire [15:0] param_wdata = host_write_en ? cmd_data24 : param_writeback;

  // RAM is just step, count, vol so we waste most of the RAM
  wire [7:0] param_raddr = {3'd0, slot_chan, slot_phase[1:0]};

  wire [2:0] param_wchan = host_write_en ? cmd_chan24 : slot_chan;
  // self-write always hits slot 1 (count)
  // host can write step or voll/volr but not count
  // TODO: FIFO clear should reset phase; count should not run until
  // valid data is present in the FIFO
  wire [1:0] param_widx = host_write_en ? {~cmd_step24, cmd_volr24} : 2'd1;
  wire [7:0] param_waddr = {3'd0, param_wchan, param_widx};

  wire [15:0] param_rdata;
  ram256x16 param_ram(.rclk(clk24),
                      .re(1'b1),
                      .raddr(param_raddr),
                      .rdata(param_rdata),
                      .wclk(clk24),
                      .we(param_we),
                      .waddr(param_waddr),
                      .wdata(param_wdata));

  // need to latch step since the RAM output flop is used for count
  wire latch_step = slot_phase == 6'd1;
  wire [15:0] step;
  dff #(16) step_dff(.clk(clk24),
                     .rst_n(rst24_n),
                     .en(latch_step),
                     .d(param_rdata[15:0]),
                     .q(step));

  wire [16:0] counter = {1'b0, param_rdata[15:0]};
  // always add 1 since a step of 0 is useless and Cin is free
  wire [16:0] counter_inc = counter + {1'b0, step} + 17'd1;

  // carry out -> need sample
  wire expired = counter_inc[16];
  wire [15:0] next_counter = counter_inc[15:0];
  assign param_writeback = next_counter;
  // these can happen before we send a pop
  // we align the sample read so it's captured by the time volume is read out
  assign sample_read = slot_phase == 6'd0;
  assign sample_capture = slot_phase == 6'd1;
  assign sample_advance = !empty_read && expired && slot_phase == 6'd2;
  // We need to filter empty read cycles and only look at ones where
  // the sample hardware _could_ have advanced and didn't.
  assign no_sample_advance = !empty_read && !expired && slot_phase == 6'd2;


  // volume and mixing

  wire latch_voll = slot_phase == 6'd3;
  wire latch_volr = slot_phase == 6'd4;
  wire [8:0] voll, volr;
  dff #(9) voll_dff(.clk(clk24),
                   .rst_n(rst24_n),
                    .en(latch_voll),
                    .d(param_rdata[8:0]),
                    .q(voll));
  dff #(9) volr_dff(.clk(clk24),
                    .rst_n(rst24_n),
                    .en(latch_volr),
                    .d(param_rdata[8:0]),
                    .q(volr));

  // clear when counter is about to wrap
  wire mix_clr = slot_count == '1;
  wire mix_start = slot_phase == 6'h10; // need to wait for ADPCM decode
  // TODO: wasteful, can reuse multiplier between L/R
  // That said, it is a shift/add multiplier so not that large...
  wire [15:0] mixl, mixr;
  sample_mix sample_mixl(.clk(clk24),
                         .rst_n(rst24_n),
                         .clr(mix_clr),
                         .start(mix_start),
                         .sample_in(sample),
                         .volume(voll),
                         .sample_out(mixl),
                         .done());
  sample_mix sample_mixr(.clk(clk24),
                        .rst_n(rst24_n),
                        .clr(mix_clr),
                        .start(mix_start),
                        .sample_in(sample),
                        .volume(volr),
                        .sample_out(mixr),
                        .done());

  // TODO: we can avoid the need for this staging flop if we synchronize the
  // I2S output stage with our audio generation
  dff #(16) audio_l_dff(.clk(clk24),
                        .rst_n(rst24_n),
                        .en(mix_clr),
                        .d(mixl),
                        .q(audio_l));
  dff #(16) audio_r_dff(.clk(clk24),
                        .rst_n(rst24_n),
                        .en(mix_clr),
                        .d(mixr),
                        .q(audio_r));
endmodule

`default_nettype wire
