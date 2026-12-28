`default_nettype none

`include "commands.svh"

module top(input wire         clk24,
           input wire         clk20,
           input wire         clk16,
           input wire         clk10,
           inout wire [23:1]  ab,
           inout wire [15:0]  db,
           // M68K interface
           inout wire         as_n,
           inout wire         lds_n,
           inout wire         uds_n,
           inout wire         rw,
           output logic [2:0] fc,
           input wire         berr_n,
           input wire         dtack_n,
           output logic       dtack_drv_n,
           input wire         iddir,
           output logic       irq2_n,
           output logic       irq4_n,
           input wire         iack2_n,
           input wire         iack4_n,
           input wire         exreset_n,
           output logic       br_n,
           input wire         bg_n,
           input wire         bgack_n,
           output logic       bgack_drv_n,
           // Bus drivers
           output logic       addr_dir,
           output logic       data_dir,
           output logic       xltr_oe_n,
           // DMAC
           input wire         exown_n,
           output wire        exown_drv_n,
           output wire        expcl_n,
           output wire        exreq_drv_n,
           input wire         exack_n,
           // DAC
           output wire        bick,
           output wire        smute,
           output wire        lrck,
           output wire        sdti,
           // PSRAM
           output wire         ram_oe_n,
           output wire         ram_ce_n,
           // SPI
           output wire         ss,
           output wire         sck,
           output wire         si,
           input wire          so,
           // this is really just an input but lint is spooked by the IOB driver
           inout wire [2:1]    dip,
           // MIDI
           input wire          midi_in,
           output wire         midi_out);

  localparam logic [23:0] BASE_ADDRESS = 24'hECC000;

  localparam QUEUE_LOGDEPTH = 4;

  logic [$bits(ab):1] addr_out, addr_in;
  logic [$bits(db)-1:0] data_out, data_in;

  wire rst10_n, rst16_n, rst24_n;
  sync #(.N(4)) rst10_sync(.clk(clk10), .d(exreset_n), .q(rst10_n));
  sync #(.N(4)) rst16_sync(.clk(clk16), .d(exreset_n), .q(rst16_n));
  sync #(.N(4)) rst24_sync(.clk(clk24), .d(exreset_n), .q(rst24_n));

  logic [15:0] biu_data;
  logic biu_data_vld;
  logic [1:0] biu_data_mask;
  logic biu_data_first;
  logic [23:1] biu_fetch_addr;
  logic [1:0] biu_fetch_mask;
  logic biu_fetch_first;
  logic biu_addr_req;
  logic biu_addr_ack;

  // could be an LDS/UDS output latch if we wanted this
  logic [1:0] fetch_mask;

  // sample word is part of new batch of fetches, needed for ADPCM decoder reset
  logic fetch_first;

  wire [15:0] pcm_l;
  wire [15:0] pcm_r;
  wire [15:0] mix_l;
  wire [15:0] mix_r;

  // latch the register selector when we have a new transfer
  logic [7:0] reg_sel;

  // latch data strobes for blocks that need byte enables
  logic [1:0] ds_ff;
  wire lds_ff = ds_ff[0];
  wire uds_ff = ds_ff[1];

  wire clr_sel = reg_sel == 8'h80;

  logic cmd_vld;
  wire cmd_start, cmd_stop;
  wire [2:0] cmd_frontend_reg = reg_sel[2:0];
  wire [2:0] cmd_chan = reg_sel[6:4];

  // TODO: move bus state machine into BIU module

  enum {IDLE,
        SLAVE_READ,
        SLAVE_WRITE,
        SLAVE_WAIT0,
        SLAVE_WAIT1,
        SLAVE_WAIT2,
        MASTER_GRANT_WAIT,
        MASTER_ADDRESS_WAIT,
        MASTER_ADDRESS,
        MASTER_DATA,
        MASTER_DATA_WAIT,
        MASTER_DONE_WAIT,
        MASTER_DONE} bus_fsm_state;

  // pulse for command valid, held until acceptance (may be implicit)
  logic write_pulse;
  // okay unless we add waited reads
  wire read_pulse = bus_fsm_state == SLAVE_READ;

  wire pcm8_mode;
  wire mercury_mode = ~pcm8_mode;
  // command encoding
  wire global_cmd = pcm8_mode && reg_sel[7:6] == 2'b10;
  wire meta_cmd = reg_sel[7:6] == 2'b11;
  wire [2:0] cmd_sel = reg_sel[2:0];
  wire backend_cmd = pcm8_mode & ~global_cmd & ~meta_cmd & reg_sel[3];
  // no need to wait for FIFO push
  // TODO: clean up
  wire backend_wait_cmd = backend_cmd && cmd_sel != 3'h4;
  wire frontend_cmd = pcm8_mode & ~global_cmd & ~meta_cmd & ~reg_sel[3];
  wire backend_cmd_rdy; // will be driven later
  wire backend_cmd_vld = (write_pulse & (backend_cmd | global_cmd)) |
       biu_data_vld;
  wire cmd_rdy = !backend_wait_cmd | backend_cmd_rdy;
  logic [2:0] cmd_enc;
  always_comb begin
    cmd_enc = 'x;
    if(global_cmd) begin
      case(cmd_sel)
        3'h0: cmd_enc = `CMD_STOP;
        3'h1: cmd_enc = `CMD_PLAY;
        3'h2: cmd_enc = `CMD_PLAY; // actually DMA disable but we need a NOP
        default:;
      endcase
    end else if(backend_cmd) begin
      case(cmd_sel)
        3'h0: cmd_enc = `CMD_STEP;
        3'h1: cmd_enc = `CMD_VOL; // TODO: actually left
        3'h2: ; // TODO: actually right
        3'h3: cmd_enc = `CMD_FORM;
        3'h4: cmd_enc = `CMD_PUSH;
        default:; // unused
      endcase
    end
  end

  assign cmd_stop = write_pulse && pcm8_mode && reg_sel == 8'h80;
  assign cmd_start = write_pulse && pcm8_mode && reg_sel == 8'h81;
  wire cmd_dmaset = write_pulse && pcm8_mode && reg_sel == 8'h82;
  wire cmd_spictrl = write_pulse && reg_sel == 8'hC0;
  wire cmd_pcmmode = write_pulse && reg_sel == 8'hC2;
  // decode the first 256B of PCM space as Mercury regs when in that mode
  wire cmd_mercury = write_pulse && mercury_mode && !reg_sel[7];

  wire dma_disable;
  dff dma_disable_ff(.clk(clk10),
                     .rst_n(rst10_n),
                     .en(cmd_dmaset),
                     .d(biu_data[0]),
                     .q(dma_disable));

  wire popped;
  wire [2:0] popped_idx;

  wire [7:0] fifo_pop = {7'h0, popped} << popped_idx;

  logic biu_master_req, biu_master_ack;
  logic biu_done_req, biu_done_ack;
  wire fetch_reg_write = write_pulse & frontend_cmd;
  wire [2:0] biu_fetch_chan;
  wire [7:0] fetch_active;
  wire [7:0] fetch_irq;
  // needs to happen on the same cycle as the read so we don't lose IRQs
  wire fetch_irq_ack = read_pulse && pcm8_mode && reg_sel == 8'h83;

  // TODO: this really needs more than just DMA status
  wire [7:0] cmd_done = ~fetch_active;
  assign irq4_n = ~|fetch_irq;
  sample_fetch #(.LOGDEPTH(QUEUE_LOGDEPTH))
  sample_fetch(.clk10,
               .rst10_n,
               .fetch_active,
               .fetch_irq,
               .fetch_irq_ack,
               .reg_write(fetch_reg_write),
               .reg_chan(cmd_chan),
               .reg_idx(cmd_frontend_reg),
               .fifo_pop,
               .start(cmd_start),
               .stop(cmd_stop),
               .biu_addr_ack,
               .biu_data,
               .biu_fetch_addr,
               .biu_fetch_chan,
               .biu_fetch_mask,
               .biu_fetch_first,
               .biu_addr_req,
               .biu_master_req,
               .biu_master_ack,
               .biu_done_req,
               .biu_done_ack);

  sample_fifo #(.LOGDEPTH(QUEUE_LOGDEPTH))
  sample_fifo(.clk10,
              .rst10_n,
              .clk24,
              .rst24_n,
              .cmd_vld(backend_cmd_vld),
              .cmd_enc,
              .cmd_data(biu_data),
              .cmd_mask(biu_data_mask),
              .cmd_first(biu_data_first),
              .cmd_chan,
              .cmd_rdy(backend_cmd_rdy),
              .audio_l(pcm_l),
              .audio_r(pcm_r),
              .popped_idx(popped_idx),
              .popped(popped));

  wire bick_out, sdti_out, lrck_out;
  i2s_tx i2s_tx(.clk24,
                .rst24_n,
                .in_l(mix_l),
                .in_r(mix_r),
                .smute,
                .bick(bick_out),
                .sdti(sdti_out),
                .lrck(lrck_out),
                .sample());

  logic card_is_master;
  // ensure we can't accidentally select ourselves via a wayward DMA
  // TODO: need to handle elsewhere as we don't observe BGACK and won't get a
  // timeout failure
  // PCM8PPM1 wants address holes at $ECC000 and $ECC100.
  wire address_hole = mercury_mode && !addr_in[7];
  wire address_hit = addr_in[23:9] == BASE_ADDRESS[23:9] && !address_hole;
  // All 3 of these signals are async and rely on the fact that the 3 features
  // exposed by the card are more or less independent and just share I/O
  // buffers.
  wire cardsel = !card_is_master && (address_hit || !iack4_n);
  wire midisel; // assigned later
  wire ramsel;  // ditto


  // less ambiguous name
  wire data_dir_in = card_is_master | iddir;
  assign data_dir = data_dir_in | !exreset_n;

  wire addr_dir_in = !card_is_master;
  assign addr_dir = addr_dir_in | !exreset_n;

  // TODO: Mach-2p leaves this unconnected, which means it's pulled high
  assign exown_drv_n = 1'b1;
  // assign exown_drv_n = !card_is_master;

  assign fc = (card_is_master) ? 3'b101 : 3'b111;

  // output management
  localparam REG_IN_NO_OUT  = 6'b0000_00;
  localparam SIMPLE_IN_TRI_OUT = 6'b1010_01;
  localparam SIMPLE_IN_REG_OUT = 6'b0101_01;

  wire as_out_n, as_in_n;
  wire lds_out_n, lds_in_n;
  wire uds_out_n, uds_in_n;
  wire rw_out, rw_in;

  wire [2:1] dip_in;

  wire fpga_addr_oe = !addr_dir;
  wire fpga_data_oe = !data_dir & (cardsel | midisel);

  /* verilator lint_off PINMISSING */
  generate
    for(genvar i = 1; i <= $bits(ab); i++) begin
      // TODO: register the address outputs here to save on LC flops
      SB_IO #(.PIN_TYPE(SIMPLE_IN_TRI_OUT))
      addr_io (.D_OUT_0(addr_out[i]),
	           .OUTPUT_ENABLE(fpga_addr_oe),
	           .PACKAGE_PIN(ab[i]),
	           .D_IN_0(addr_in[i]));
    end
    for(genvar i = 0; i < $bits(db); i++) begin
      SB_IO #(.PIN_TYPE(SIMPLE_IN_TRI_OUT))
      data_io (.D_OUT_0(data_out[i]),
	           .OUTPUT_ENABLE(fpga_data_oe),
	           .PACKAGE_PIN(db[i]),
	           .D_IN_0(data_in[i]));
    end

    // manually instance the DIP IOB so we can enable the pull-up and flop for
    // timing
    for(genvar i = 1; i <= $bits(dip); i++) begin
      SB_IO #(.PIN_TYPE(REG_IN_NO_OUT),
              .PULLUP(1'b1))
      dip_io (.PACKAGE_PIN(dip[i]),
	          .D_IN_0(dip_in[i]),
              .INPUT_CLK(clk10));
    end
  endgenerate

  // some of these may be used as clocks by the DAC, so we want to register
  // them to make sure they transition cleanly and with consistent phase
  SB_IO #(.PIN_TYPE(SIMPLE_IN_REG_OUT))
  bick_io (.D_OUT_0(bick_out),
           .OUTPUT_CLK(clk24),
	       .PACKAGE_PIN(bick));
  SB_IO #(.PIN_TYPE(SIMPLE_IN_REG_OUT))
  sdti_io (.D_OUT_0(sdti_out),
           .OUTPUT_CLK(clk24),
	       .PACKAGE_PIN(sdti));
  SB_IO #(.PIN_TYPE(SIMPLE_IN_REG_OUT))
  lrck_io (.D_OUT_0(lrck_out),
           .OUTPUT_CLK(clk24),
	       .PACKAGE_PIN(lrck));

  // bus control signals
  SB_IO #(.PIN_TYPE(SIMPLE_IN_TRI_OUT))
  as_io (.D_OUT_0(as_out_n),
	     .OUTPUT_ENABLE(!addr_dir),
	     .PACKAGE_PIN(as_n),
	     .D_IN_0(as_in_n));
  SB_IO #(.PIN_TYPE(SIMPLE_IN_TRI_OUT))
  lds_io (.D_OUT_0(lds_out_n),
	      .OUTPUT_ENABLE(!addr_dir),
	      .PACKAGE_PIN(lds_n),
	      .D_IN_0(lds_in_n));
  SB_IO #(.PIN_TYPE(SIMPLE_IN_TRI_OUT))
  uds_io (.D_OUT_0(uds_out_n),
	      .OUTPUT_ENABLE(!addr_dir),
	      .PACKAGE_PIN(uds_n),
	      .D_IN_0(uds_in_n));
  SB_IO #(.PIN_TYPE(SIMPLE_IN_TRI_OUT))
  rw_io (.D_OUT_0(rw_out),
	     .OUTPUT_ENABLE(!addr_dir),
	     .PACKAGE_PIN(rw),
	     .D_IN_0(rw_in));

  /* verilator lint_on PINMISSING */

  // we never write
  assign rw_out = 1'b1;

  wire midi_dtack;
  wire [15:0] midi_rdata;
  assign midi_rdata[15:8] = '1; // TODO: original should pull up, right?
  midi midi(.clk16,
            .rst16_n,
            .ab(addr_in),
            .as_n(as_in_n),
            .lds_n(lds_in_n),
            .rw(rw_in),
            .sel(midisel),
            .dtack(midi_dtack),
            .rdata(midi_rdata[7:0]),
            .wdata(data_in[7:0]),
            .midi_out,
            .irq_n(irq2_n),
            .iack_n(iack2_n));

  // TODO: move
  wire ram_dtack;
  // invert order and polarity to match PCB silkscreen
  wire [1:0] dip_swizzle= ~{dip_in[1], dip_in[2]};
  psram_ctrl psram_ctrl(.clk10,
                        .rst10_n,
                        .dip(dip_swizzle),
                        .ab(addr_in),
                        .as_n(as_in_n),
                        .lds_n(lds_in_n),
                        .uds_n(uds_in_n),
                        .rw(rw_in),
                        .ram_oe_n,
                        .ram_ce_n,
                        .ram_dtack,
                        .ramsel);

  // wired to flash for in-system programming
  wire [15:0] spi_rdata;
  spi_master spi_master(.clk10,
                        .rst10_n,
                        .we(cmd_spictrl),
                        .wdata(biu_data),
                        .rdata(spi_rdata),
                        .sck,
                        .ss,
                        .si,
                        .so);

  // Mercury Unit emulation
  wire [15:0] mercury_rdata;
  wire [15:0] mercury_l, mercury_r;
  wire exreq_raw_n;
  wire expcl_raw_n;
  // Technically mixing domains on these pins but these pins only feed the DMAC
  // anyway and should be okay.
  assign exreq_drv_n = exreq_raw_n | pcm8_mode;
  assign expcl_n = expcl_raw_n | pcm8_mode;
  mercury mercury(.clk10,
                  .rst10_n,
                  .clk24,
                  .rst24_n,
                  .lds(lds_ff),
                  .uds(uds_ff),
                  .write_pulse(cmd_mercury),
                  .addr(reg_sel[6:0]),
                  .wdata(biu_data),
                  .rdata(mercury_rdata),
                  .exreq_n(exreq_raw_n),
                  .exack_n,
                  .expcl_n(expcl_raw_n),
                  .audio_l(mercury_l),
                  .audio_r(mercury_r));

  // Mercury emulation register banking
  // Resets into Mercury Unit emulation mode
  dff mercury_mode_ff(.clk(clk10),
                      .rst_n(rst10_n),
                      .en(cmd_pcmmode),
                      .d(biu_data[0]),
                      .q(pcm8_mode));

  // Need to sync mercury control bit into audio domain
  wire mercury_audio;
  sync mercury_audio_sync(.clk(clk24), .d(mercury_mode), .q(mercury_audio));

  assign mix_l = mercury_audio ? mercury_l : pcm_l;
  assign mix_r = mercury_audio ? mercury_r : pcm_r;

  wire dtack_n_sync;
  sync #(.N(2)) dtack_sync_gen(.clk(clk10), .d(dtack_n), .q(dtack_n_sync));


  // AS is synchronized but the bus handshake needs a delayed copy to match the
  // DTACK timing so we can follow them together.
  wire as_n_sync;
  sync #(.N(2)) as_sync_gen(.clk(clk10), .d(as_in_n), .q(as_n_sync));

  // This synchronizer must be 1 flop longer than AS/DTACK to work around a bug
  // in the XVI's CDC: In 16MHz mode, assertion of AS may be missed until a
  // cycle after AS, so we need to give it a cycle to arrive before we start
  // looking at DTACK/AS.
  wire bg_n_sync;
  sync #(.N(3)) bg_sync_gen(.clk(clk10), .d(bg_n), .q(bg_n_sync));

  // Address is not CDCed so we need to qualify it on the synced AS. There
  // may be a way to do this with fewer delays but I have yet to find one that
  // works. This also means we must wait for this to clear out after each slave
  // access.
  wire card_slave_en;
  sync cs_sync_gen (.clk(clk10), .d(!as_in_n & cardsel), .q(card_slave_en));

  logic [15:0] data_out_reg;
  assign data_out = (midisel) ? midi_rdata : data_out_reg;

  // needs to be combinational so we respond fast enough
  // TODO: may need qualification with card address select to work at 24MHz
  // Does not seem to matter. How about 030?
  // TODO: awful hack to deal with backend command status
  // TODO: better term grouping
  wire reg_dtack = bus_fsm_state == SLAVE_WAIT0;
  assign dtack_drv_n = ~(~as_in_n & (reg_dtack | ram_dtack | midi_dtack));

  // we only access full words
  // TODO: we could technically mask only the bytes we want but does it ever
  // matter???
  assign lds_out_n = as_out_n;
  assign uds_out_n = as_out_n;

  // TODO: get rid of this signal
  logic as_drv_n;
  assign as_out_n = as_drv_n;

  wire ready_to_master = !br_n & !bg_n_sync & as_n_sync & dtack_n_sync;

  // Translator is on if X68K wants card access or if ram is selected and we're
  // not doing a self-read. Card DMA from card RAM must not turn on the
  // translator as it would drive fight with the card RAM.
  logic maybe_xltr_oe_n;
  assign xltr_oe_n = ramsel ? card_is_master :
                     midisel ? 1'b0 : maybe_xltr_oe_n;

  // TODO: this just sends the level 4 autovector because we don't expose VPA.
  // We may as well properly support vectored IRQs.
  wire [7:0] fetch_irq_vec = 8'h28;
  // active-high flopped copy of iack4_n that we latch when known-stable
  logic iack4_ff;

  always_ff @(posedge clk10) begin
    if(!rst10_n) begin
      write_pulse     <= '0;
      ds_ff           <= '0;
      bus_fsm_state   <= IDLE;
      card_is_master  <= '0;
      addr_out        <= '0;
      fetch_mask      <= '0;
      fetch_first     <= '0;
      biu_addr_ack    <= '0;
      biu_data_vld    <= '0;
      biu_data_mask   <= '0;
      biu_data_first  <= '0;
      br_n            <= 1'b1;
      as_drv_n        <= 1'b1;
      bgack_drv_n     <= 1'b1;
      maybe_xltr_oe_n <= 1'b1;
      reg_sel         <= '0;
      biu_master_ack  <= '0;
      biu_done_ack    <= '0;
      iack4_ff        <= '0;
    end else begin
      biu_master_ack  <= '0;
      biu_done_ack    <= '0;
      // bus FSM control
      case(bus_fsm_state)
        IDLE: begin
          // Disable the data bus drivers by default
          maybe_xltr_oe_n <= 1'b1;
          // If there is a fetch request, indicate we'd like control of the bus.
          // This latches until we clear it after becoming master.
          // Do not latch this while DMA is disabled.
          if(biu_master_req && !dma_disable) br_n <= 1'b0;
          // Prioritize CPU-side access over our own sample fetches.
          if(card_slave_en) begin
            // latch iack4 state now that it's known-stable
            iack4_ff <= !iack4_n;
            // latch the register register select
            reg_sel <= addr_in[8:1];
            // activate the data bus drivers early
            maybe_xltr_oe_n <= 1'b0;
            // Icarus has an... interesting interpretation of the spec
            // surrounding ternary assignments of enums, so we just use a
            // conditional.
            // https://github.com/steveicarus/iverilog/issues/280
            if(rw_in) bus_fsm_state <= SLAVE_READ;
            else bus_fsm_state <= SLAVE_WRITE;
          end else if(ready_to_master) begin
            // We aren't allowed to deassert BR once asserted, so we go through
            // the arbitration sequence even if an intervening write cleared the
            // pending request. We'll just waste a few cycles going in and out
            // of master mode in this case.
            // TODO: we don't have BGACK as an input. Outside X68K makes it
            // look like we don't need it.
            // If bus granted and no txn in-progress, transition to master.
            // Acknowledge the bus grant, we now control the bus
            card_is_master <= 1'b1;
            bgack_drv_n <= 1'b0;
            bus_fsm_state <= MASTER_GRANT_WAIT;
          end
        end
        SLAVE_READ: begin
          if(iack4_ff) begin
            data_out_reg <= {8'h00, fetch_irq_vec};
          end else if(meta_cmd) begin
            case(reg_sel)
              8'hC0: data_out_reg <= spi_rdata;
              8'hC2: data_out_reg <= {15'h0000, pcm8_mode};
              default: data_out_reg <= 16'hBEEF; // Unimplemented
            endcase
          end else if(pcm8_mode) begin
            case(reg_sel)
              8'h00: data_out_reg <= 16'hCAFE; // TODO: version
              8'h02: data_out_reg <= {8'h00, cmd_done};
              8'h83: data_out_reg <= {8'h00, fetch_irq};
              default: data_out_reg <= 16'hBEEF; // Unimplemented
            endcase
          end else begin
            data_out_reg <= mercury_rdata;
          end
          // TODO: if for some deranged reason we want to support the atomic
          // RMW cycle, here's where we'd look for the LDS/UDS/RW change and
          // move to the write state
          bus_fsm_state <= SLAVE_WAIT0;
        end
        SLAVE_WRITE: begin
          // wait for at least one strobe and ability to accept command
          if(!(lds_in_n & uds_in_n) && cmd_rdy) begin
            // register write
            biu_data <= data_in;
            write_pulse <= 1'b1;
            ds_ff <= ~{uds_in_n, lds_in_n};
            bus_fsm_state <= SLAVE_WAIT0;
          end
        end
        SLAVE_WAIT0: begin
          // DTACK asserted here via combinational logic above
          write_pulse <= 1'b0;
          // wait for AS deassertion
          if(as_in_n) begin
            // now we can deassert DTACK and end the bus cycle
            maybe_xltr_oe_n <= 1'b1;
            bus_fsm_state <= SLAVE_WAIT1;
          end
        end
        SLAVE_WAIT1: begin
          // this is to give the address synchronizer time to clear
          bus_fsm_state <= SLAVE_WAIT2;
        end
        SLAVE_WAIT2: begin
          // same as above
          bus_fsm_state <= IDLE;
        end
        MASTER_GRANT_WAIT: begin
          // wait for BG to deassert before proceeding
          // Motorola docs don't indicate this is necessary, but we get sample
          // corruption if we don't do it :-/
          // TODO: we can actually use a 1-cycle earlier version of the bg_n
          // sync chain to respond a little earlier.
          br_n <= 1'b1;
          biu_master_ack <= 1'b1;
          if(bg_n_sync) begin
            // deassert the bus request and hold acknowledge until done
            maybe_xltr_oe_n <= 1'b0;
            bus_fsm_state <= MASTER_ADDRESS_WAIT;
          end
        end
        MASTER_ADDRESS_WAIT: begin
          biu_data_vld <= 1'b0;
          // TODO: channel prioritization
          // done fetching?
          if(biu_done_req) begin
            bus_fsm_state <= MASTER_DONE_WAIT;
          end if(dtack_n_sync && biu_addr_req) begin
            biu_addr_ack <= 1'b1;
            // TODO: gross hack to make bus master mode send push FIFO commands
            reg_sel <= {1'b0, biu_fetch_chan, 4'hC};
            addr_out <= biu_fetch_addr;
            fetch_mask <= biu_fetch_mask;
            fetch_first <= biu_fetch_first;
            biu_data_vld <= 1'b0; // clear previous valid pulse
            bus_fsm_state <= MASTER_ADDRESS;
          end
        end
        MASTER_ADDRESS: begin
          biu_addr_ack <= 1'b0;
          // TODO: can probably get away with shorter timing
          as_drv_n <= 1'b0;
          bus_fsm_state <= MASTER_DATA;
        end
        MASTER_DATA: begin
          // wait for the slave to ACK the transfer
          if(!dtack_n_sync) begin
            as_drv_n <= 1'b1;
            // latch the return data
            biu_data <= data_in;
            biu_data_vld <= 1'b1;
            biu_data_mask <= fetch_mask;
            biu_data_first <= fetch_first;
            bus_fsm_state <= MASTER_ADDRESS_WAIT;
          end
        end
        MASTER_DONE_WAIT: begin
          // bus mastering complete
          biu_data_vld <= 1'b0; // valid pulse must be cleared
          maybe_xltr_oe_n <= 1'b1;
          card_is_master <= 1'b0;
          bus_fsm_state <= MASTER_DONE;
        end
        MASTER_DONE: begin
          biu_done_ack <= 1'b1;
          bgack_drv_n <= 1'b1;
          bus_fsm_state <= IDLE;
        end
      endcase
    end
  end
endmodule

`default_nettype wire
