`default_nettype none

module top(input wire         clk24,
           input wire         clk16,
           input wire         clk10,
           inout wire [23:1]  ab,
           inout wire [15:0]  db,
           input wire         as_n,
           output logic       as_drv_n,
           input wire         lds_n,
           output logic       lds_drv_n,
           input wire         uds_n,
           output logic       uds_drv_n,
           input wire         rw,
           output logic       rw_drv_n,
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
           output logic       bgack_n,
           output logic       addr_dir,
           output logic       data_dir,
           output logic       xltr_oe_n,
           output logic       exown_drv_n,
           output logic       expcl_n,
           output logic       exreq_drv_n,
           output logic [2:0] fc,
           output logic       bick,
           output logic       smute,
           output logic       lrck,
           output logic       sdti);

  localparam logic [23:0] BASE_ADDRESS = 24'hEAFA00;

  wire rst24_n;
  sync #(.N(4)) rst24_sync(.clk(clk24), .d(exreset_n), .q(rst24_n));

  logic [23:1] cmd_addr;
  logic [22:0] cmd_len;
  logic [15:0] cmd_rate;
  struct packed {
    logic fmt_loop;
    logic fmt_unsigned;
    logic fmt_8bit;
  } cmd_format;
  logic biu_ack;
  logic [15:0] biu_data;
  logic biu_data_vld;
  logic [31:0] audio_l;
  logic [31:0] audio_r;
  logic [23:1] biu_fetch_addr;
  logic biu_addr_vld;
  logic [7:0] biu_critical;
  logic [7:0] cmd_done;

  // latch the register selector when we have a new transfer
  logic [3:0] reg_sel;

  wire clr_sel = reg_sel == 4'h9;

  logic [7:0] cmd_vld;
  wire [7:0] clr_mask = {8{clr_sel}};
  wire [7:0] cmd_set = cmd_vld & ~clr_mask & cmd_done;
  wire [7:0] cmd_clr = cmd_vld & clr_mask;
  wire [7:0] cmd_vld_qual = cmd_set | cmd_clr;

  // TODO: move bus state machine into BIU module

  // TODO: more channels
  assign biu_critical[7:1] = '0;
  assign cmd_done[7:1] = '0;

  sample_fetch #(.LOGDEPTH(4))
  sample_fetch(.clk24,
               .rst24_n,
               .cmd_addr,
               .cmd_len,
               .cmd_vld(cmd_vld_qual[0]),
               .cmd_clr(cmd_clr[0]),
               .cmd_rate,
               .cmd_8bit(cmd_format.fmt_8bit),
               .cmd_unsigned(cmd_format.fmt_unsigned),
               .biu_data,
               .biu_data_vld,
               .audio_l,
               .audio_r,
               .biu_fetch_addr,
               .biu_addr_vld,
               .biu_ack,
               .biu_critical(biu_critical[0]),
               .cmd_done(cmd_done[0]));

  i2s_tx i2s_tx(.clk24,
                .rst24_n,
                .in_l(audio_l),
                .in_r(audio_r),
                .smute,
                .bick,
                .sdti,
                .lrck);

  logic [$bits(ab):1] addr_out, addr_in;
  logic [$bits(db)-1:0] data_out, data_in;

  assign irq2_n = 1'b1;
  assign irq4_n = 1'b1;
  assign expcl_n = 1'b1;
  assign exreq_drv_n = 1'b1;

  logic card_is_master;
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
  // simple input, tristate output
  localparam SIMPLE_IN_TRI_OUT = 6'b1010_01;
  generate
    /* verilator lint_off PINMISSING */
    for(genvar i = 1; i <= $bits(ab); i++) begin
      SB_IO #(.PIN_TYPE(SIMPLE_IN_TRI_OUT))
      addr_io (.D_OUT_0(addr_out[i]),
	           .OUTPUT_ENABLE(!addr_dir),
	           .PACKAGE_PIN(ab[i]),
	           .D_IN_0(addr_in[i]));
    end
    for(genvar i = 0; i < $bits(db); i++) begin
      SB_IO #(.PIN_TYPE(SIMPLE_IN_TRI_OUT))
      data_io (.D_OUT_0(data_out[i]),
	           .OUTPUT_ENABLE(!data_dir),
	           .PACKAGE_PIN(db[i]),
	           .D_IN_0(data_in[i]));
    end
    /* verilator lint_on PINMISSING */
  endgenerate

  // we never write
  assign rw_drv_n = 1'b1;

  // ensure we can't accidentally select ourselves via a wayward DMA
  // TODO: need to handle elsewhere as we don't observe BGACK and won't get a
  // timeout failure
  wire cardsel = !card_is_master && addr_in[23:5] == BASE_ADDRESS[23:5];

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
        MASTER_DONE}
       bus_fsm_state;

  // Address is not CDCed so we need to qualify it on the synced AS. This also
  // means we must wait for this to clear out after each slave access.
  // This synchronizer must be one stage longer than the other control signal
  // synchronizers so we know they won't miss an edge. This could be an issue on
  // OCed 10MHz systems, where Fbus >= 0.5*Fcard
  wire card_slave_en;
  sync #(3) cs_sync_gen (.clk(clk24), .d(!as_n & cardsel), .q(card_slave_en));
  // need synchronized copies of LDS/UDS/RW for 24MHz domain
  // combine LDS/UDS because we don't care about byte writes
  wire ds24_n;
  sync ds24_sync(.clk(clk24), .d(lds_n & uds_n), .q(ds24_n));
  wire rw24;
  sync rw24_sync(.clk(clk24), .d(rw), .q(rw24));


  logic [15:0] data_out_reg;
  assign data_out = data_out_reg;

  // needs to be combinational so we respond fast enough
  // TODO: will an OCed system cause issues here?
  assign dtack_drv_n = !(!as_n && bus_fsm_state == SLAVE_WAIT0);

  // we only access full words
  assign lds_drv_n = as_drv_n;
  assign uds_drv_n = as_drv_n;

  // Parts of bus arb must happen at bus clock to work around a Sharp oversight
  // in CDC design described below:

  // This synchronizer must be 1 flop longer than AS/DTACK.
  // In XVI's 16MHz mode, assertion of AS may be missed until a cycle after BG,
  // so we need to give it a bus clock cycle to arrive before we start looking
  // at DTACK/AS.
  wire bg10_n;
  sync #(.N(3)) bg10_sync(.clk(clk10), .d(bg_n), .q(bg10_n));

  // DTACK isn't synchronized at all so we need copies at both 10 and 24
  wire dtack10_n;
  sync #(.N(2)) dtack10_sync(.clk(clk10), .d(dtack_n), .q(dtack10_n));
  wire dtack24_n;
  sync #(.N(2)) dtack24_sync(.clk(clk24), .d(dtack_n), .q(dtack24_n));

  // AS is already bus clock synchronized but the arb handshake needs a delayed
  // copy to match the DTACK timing so we can follow them together.
  wire as10_n;
  sync #(.N(2)) as10_sync(.clk(clk10), .d(as_n), .q(as10_n));
  wire as24_n;
  sync #(.N(2)) as24_sync(.clk(clk24), .d(as_n), .q(as24_n));

  wire ready_to_master10 = !bg10_n & as10_n & dtack10_n;
  wire ready_to_master;
  sync ready_to_master_sync(.clk(clk24),
                            .d(ready_to_master10),
                            .q(ready_to_master));

  always_ff @(posedge clk24) begin
    if(!rst24_n) begin
      cmd_vld    <= '0;
      bus_fsm_state  <= IDLE;
      card_is_master <= 1'b0;
      biu_ack        <= 1'b0;
      biu_data_vld   <= 1'b0;
      br_n           <= 1'b1;
      as_drv_n       <= 1'b1;
      bgack_n        <= 1'b1;
      xltr_oe_n      <= 1'b1;
      reg_sel        <= '0;
    end else begin
      // bus FSM control
      case(bus_fsm_state)
        IDLE: begin
          cmd_vld <= '0; // reset pending command
          // Disable the data bus drivers by default
          xltr_oe_n <= 1'b1;
          // If there is a fetch request, indicate we'd like control of the bus.
          // This latches until we clear it after becoming master.
          if(|biu_critical) br_n <= 1'b0;
          // Prioritize CPU-side access over our own sample fetches.
          if(card_slave_en) begin
            // latch the register register select
            reg_sel <= addr_in[4:1];
            // activate the data bus drivers early
            xltr_oe_n <= 1'b0;
            // Icarus has an... interesting interpretation of the spec
            // surrounding ternary assignments of enums, so we just use a
            // conditional.
            // https://github.com/steveicarus/iverilog/issues/280
            if(rw24) bus_fsm_state <= SLAVE_READ;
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
            bgack_n <= 1'b0;
            bus_fsm_state <= MASTER_GRANT_WAIT;
          end
        end
        SLAVE_READ: begin
          // no need to wait for strobes
          case(reg_sel)
            4'h2: data_out_reg <= {8'h00, cmd_done};
            default: data_out_reg <= 16'hBEEF; // Unimplemented
          endcase
          // TODO: if for some deranged reason we want to support the atomic
          // RMW cycle, here's where we'd look for the LDS/UDS/RW change and
          // move to the write state
          bus_fsm_state <= SLAVE_WAIT0;
        end
        SLAVE_WRITE: begin
          // wait for data strobe
          if(!ds24_n) begin
            // register write
            case(reg_sel)
              // per-channel
              4'h0: cmd_addr[23:16] <= data_in[7:0];  // addr hi
              4'h1: cmd_addr[15:1]  <= data_in[15:1]; // addr lo
              4'h2: cmd_len[22:16]  <= data_in[6:0];  // sample length hi
              4'h3: cmd_len[15:0]   <= data_in[15:0]; // sample length lo
              4'h4: cmd_rate        <= data_in;       // sample rate divider
              4'h5: cmd_format      <= data_in[2:0];  // sample format
              // global
              4'h8, 4'h9: cmd_vld   <= data_in[7:0];  // cmd set/clear
              default:;                               // do nothing
            endcase
            bus_fsm_state <= SLAVE_WAIT0;
          end
        end
        SLAVE_WAIT0: begin
          // clear command oneshot
          cmd_vld <= '0;
          // wait for AS deassertion
          if(as24_n) begin
            // now we can deassert DTACK and end the bus cycle
            xltr_oe_n <= 1'b1;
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
          // TODO: at 24MHz, can we guarantee that the 68K doesn't see a cycle
          // where BR and BGACK are deasserted
          br_n <= 1'b1;
          // wait for BG to deassert before proceeding
          // Motorola docs don't indicate this is necessary, but we get sample
          // corruption if we don't do it :-/
          // TODO: we can actually use a 1-cycle earlier version of the bg_n
          // sync chain to respond a little earlier.
          if(!ready_to_master) begin
            xltr_oe_n <= 1'b0;
            bus_fsm_state <= MASTER_ADDRESS_WAIT;
          end
        end
        MASTER_ADDRESS_WAIT: begin
          biu_data_vld <= 1'b0;
          // TODO: channel prioritization
          // in case our fetch got aborted after request start
          if(!biu_addr_vld) begin
            bus_fsm_state <= MASTER_DONE_WAIT;
          end if(dtack24_n) begin // previous txn must be done
            biu_ack <= 1'b1;
            addr_out <= biu_fetch_addr;
            biu_data_vld <= 1'b0; // clear previous valid pulse
            bus_fsm_state <= MASTER_ADDRESS;
          end
        end
        MASTER_ADDRESS: begin
          biu_ack <= 1'b0;
          // TODO: can probably get away with shorter timing
          as_drv_n <= 1'b0;
          bus_fsm_state <= MASTER_DATA;
        end
        MASTER_DATA: begin
          // wait for the slave to ACK the transfer
          if(!dtack24_n) begin
            as_drv_n <= 1'b1;
            // latch the return data
            biu_data <= data_in;
            biu_data_vld <= 1'b1;
            // decide if we should give up the bus
            if(biu_addr_vld) begin
              bus_fsm_state <= MASTER_ADDRESS_WAIT;
            end else begin
              bus_fsm_state <= MASTER_DONE_WAIT;
            end
          end
        end
        MASTER_DONE_WAIT: begin
          // bus mastering complete
          biu_data_vld <= 1'b0; // valid pulse must be cleared
          xltr_oe_n <= 1'b1;
          card_is_master <= 1'b0;
          bus_fsm_state <= MASTER_DONE;
        end
        MASTER_DONE: begin
          bgack_n <= 1'b1;
          bus_fsm_state <= IDLE;
        end
      endcase
    end
  end
endmodule

`default_nettype wire
