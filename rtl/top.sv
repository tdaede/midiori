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

  wire rst10_n, rst24_n;
  sync #(.N(4)) rst10_sync(.clk(clk10), .d(exreset_n), .q(rst10_n));
  sync #(.N(4)) rst24_sync(.clk(clk24), .d(exreset_n), .q(rst24_n));

  logic [23:1] cmd_addr;
  logic [15:0] cmd_len;
  logic cmd_vld;
  logic biu_ack;
  logic [15:0] biu_data;
  logic biu_data_vld;
  logic [31:0] audio_l;
  logic [31:0] audio_r;
  logic [23:1] biu_fetch_addr;
  logic biu_addr_vld;
  logic cmd_done;

  logic [15:0] data_out_reg;
  assign data_out_reg = {15'd0, cmd_done};

  // TODO: move bus state machine into BIU module
  // TODO: add reset synchronizers
  sample_fetch #(.LOGDEPTH(4))
  sample_fetch(.clk10,
               .clk24,
               .rst10_n,
               .rst24_n,
               .cmd_addr,
               .cmd_len,
               .cmd_vld,
               .biu_data,
               .biu_data_vld,
               .audio_l,
               .audio_r,
               .biu_fetch_addr,
               .biu_addr_vld,
               .biu_ack,
               .cmd_done);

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
  // simple input, simple registered output
  localparam SIMPLE_IN_REG_OUT = 6'b0101_01;
  generate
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
  endgenerate

  // control signals driven when mastering
  logic as_drv_n_comb, rw_drv_n_comb, lds_drv_n_comb, uds_drv_n_comb;

  // AS
  SB_IO #(.PIN_TYPE(SIMPLE_IN_REG_OUT))
  as_io (.D_OUT_0(as_drv_n_comb),
         .PACKAGE_PIN(as_drv_n),
         .OUTPUT_CLK(clk10),
         .D_IN_0());
  // RW
  SB_IO #(.PIN_TYPE(SIMPLE_IN_REG_OUT))
  rw_io (.D_OUT_0(rw_drv_n_comb),
         .PACKAGE_PIN(rw_drv_n),
         .OUTPUT_CLK(clk10),
         .D_IN_0());

  // LDS
  SB_IO #(.PIN_TYPE(SIMPLE_IN_REG_OUT))
  lds_io (.D_OUT_0(lds_drv_n_comb),
          .PACKAGE_PIN(lds_drv_n),
          .OUTPUT_CLK(clk10),
          .D_IN_0());

  // UDS
  SB_IO #(.PIN_TYPE(SIMPLE_IN_REG_OUT))
  uds_io (.D_OUT_0(uds_drv_n_comb),
          .PACKAGE_PIN(uds_drv_n),
          .OUTPUT_CLK(clk10),
          .D_IN_0());

  // we never write
  assign rw_drv_n_comb = 1'b1;

  // ensure we can't accidentally select ourselves via a wayward DMA
  wire cardsel = !card_is_master && addr_in[23:4] == BASE_ADDRESS[23:4];

  // Iverilog can't do bit select in always_comb
  wire reg_read_sel = addr_in[2];

  // data out selection
  assign data_out = reg_read_sel ? data_out_reg : 16'hBEEF;

  enum logic [3:0] {IDLE,
                    SLAVE_READ,
                    SLAVE_WRITE,
                    SLAVE_WAIT,
                    MASTER_GRANT_WAIT0,
                    MASTER_GRANT_WAIT1,
                    MASTER_ADDRESS_WAIT,
                    MASTER_ADDRESS,
                    MASTER_DATA,
                    MASTER_DONE_WAIT,
                    MASTER_DONE}
       bus_fsm_state;

  wire dtack_n_sync;
  sync #(.N(2)) dtack_sync_gen(.clk(clk10), .d(dtack_n), .q(dtack_n_sync));

  // AS is synchronized but the bus handshake needs a delayed copy to match the
  // DTACK timing so we can follow them together.
  wire as_n_sync;
  sync #(.N(2)) as_sync_gen(.clk(clk10), .d(as_n), .q(as_n_sync));

  // This synchronizer must be 1 flop longer than AS/DTACK to work around a bug
  // in the XVI's CDC: In 16MHz mode, assertion of AS may be missed until a
  // cycle after AS, so we need to give it a cycle to arrive before we start
  // looking at DTACK/AS.
  wire bg_n_sync;
  sync #(.N(3)) bg_sync_gen(.clk(clk10), .d(bg_n), .q(bg_n_sync));

  // TODO: more commands
  logic [1:0] command;
  assign cmd_vld = command[0];

  // bus control generation
  always_comb begin
    as_drv_n_comb = 1'b1;
    lds_drv_n_comb = 1'b1;
    uds_drv_n_comb = 1'b1;
    case(bus_fsm_state)
      MASTER_ADDRESS: begin
        as_drv_n_comb = 1'b0;
        lds_drv_n_comb = 1'b0;
        uds_drv_n_comb = 1'b0;
      end
      MASTER_DATA: begin
        as_drv_n_comb = 1'b0;
        lds_drv_n_comb = 1'b0;
        uds_drv_n_comb = 1'b0;
      end
    endcase
  end

  always_ff @(posedge clk10) begin
    if(!rst10_n) begin
      command        <= '0;
      bus_fsm_state  <= IDLE;
      card_is_master <= 1'b0;
      biu_ack        <= 1'b0;
      biu_data_vld   <= 1'b0;
      dtack_drv_n    <= 1'b1;
      br_n           <= 1'b1;
      bgack_n        <= 1'b1;
      xltr_oe_n      <= 1'b1;
    end else begin
      // bus FSM control
      case(bus_fsm_state)
        IDLE: begin
          command <= '0; // reset pending command
          // disable the data bus drivers by default
          xltr_oe_n <= 1'b1;
          // Prioritize CPU-side access over our own sample fetches.
          // It should only be a few cycles until it runs another ifetch.
          if(cardsel & !as_n) begin
            // activate the data bus drivers early
            xltr_oe_n <= 1'b0;
            // TODO: do we need to synchronize RW?
            // Icarus has an... interesting interpretation of the spec
            // surrounding ternary assignments of enums, so we just use a
            // conditional.
            // https://github.com/steveicarus/iverilog/issues/280
            if(rw) bus_fsm_state <= SLAVE_READ;
            else bus_fsm_state <= SLAVE_WRITE;
          end else if(biu_addr_vld) begin
            // sample fetch unit wants to read
            bus_fsm_state <= MASTER_GRANT_WAIT0;
          end
        end
        SLAVE_READ: begin
          bus_fsm_state <= SLAVE_WAIT;
        end
        SLAVE_WRITE: begin
          // wait for byte strobe
          if(!lds_n | !uds_n) begin
            // register write
            case(addr_in[2:1])
              2'h0: cmd_addr[23:16] <= data_in[7:0];  // addr hi
              2'h1: cmd_addr[15:1]  <= data_in[15:1]; // addr lo
              2'h2: cmd_len         <= data_in;       // sample length
              2'h3: command         <= data_in[1:0];  // playback start
            endcase
            bus_fsm_state <= SLAVE_WAIT;
          end
        end
        SLAVE_WAIT: begin
          dtack_drv_n <= 1'b0;
          // wait for AS deassertion
          if(as_n) begin
            // now we can deassert DTACK and end the bus cycle
            dtack_drv_n <= 1'b1;
            xltr_oe_n <= 1'b1;
            bus_fsm_state <= IDLE;
          end
        end
        MASTER_GRANT_WAIT0: begin 
          br_n <= 1'b0;
          // TODO: we don't have BGACK as an input. Outside makes it look like
          // we don't need it.
          if(!bg_n_sync && as_n_sync && dtack_n_sync) begin
            // acknowledge the bus grant, we now control the bus
            card_is_master <= 1'b1;
            bgack_n <= 1'b0;
            bus_fsm_state <= MASTER_GRANT_WAIT1;
          end
        end
        MASTER_GRANT_WAIT1: begin
          // wait for bg to deassert before proceeding
          // Motorola docs don't indicate this is necessary, but we get sample
          // corruption if we don't do it :-/
          br_n <= 1'b1;
          if(bg_n_sync) begin
            // deassert the bus request and hold acknowledge until done
            xltr_oe_n <= 1'b0;
            bus_fsm_state <= MASTER_ADDRESS_WAIT;
          end
        end
        MASTER_ADDRESS_WAIT: begin
          biu_ack <= 1'b1;
          addr_out <= biu_fetch_addr;
          biu_data_vld <= 1'b0; // clear previous valid pulse
          bus_fsm_state <= MASTER_ADDRESS;
        end
        MASTER_ADDRESS: begin
          biu_ack <= 1'b0;
          bus_fsm_state <= MASTER_DATA;
        end
        MASTER_DATA: begin
          // wait for the slave to ACK the transfer
          // once that's happened, give up the bus
          if(!dtack_n_sync) begin
            // latch the return data
            biu_data <= data_in;
            biu_data_vld <= 1'b1;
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
          command <= '0;
          bus_fsm_state <= IDLE;
        end
      endcase
    end
  end
endmodule

`default_nettype wire
