`default_nettype none

module top(input wire        clk16,
           input wire        clk24,
           input wire        clk10,
           inout wire [23:1] ab,
           inout wire [15:0] db,
           input wire        as_n,
           output logic      as_drv_n,
           input wire        lds_n,
           output logic      lds_drv_n,
           input wire        uds_n,
           output logic      uds_drv_n,
           input wire        rw,
           output logic      rw_drv,
           input wire        dtack_n,
           output logic      dtack_drv_n,
           input wire        iddir,
           output logic      irq2_n,
           output logic      irq4_n,
           input wire        iack2_n,
           input wire        iack4_n,
           input wire        exreset_n,
           output logic      br_n,
           input wire        bg_n,
           output logic      bgack_n,
           output logic      addr_dir,
           output logic      data_dir,
           output logic      xltr_oe_n,
           output logic      exown_drv_n,
           output logic      expcl_n,
           inout wire [2:0]  fc
           /*
           output logic      bick,
           output logic      smute,
           output logic      lrck,
           output logic      sdti
            */
           );

  localparam logic [23:0] BASE_ADDRESS = 24'hEAFA00;

  wire clk = clk10;
  /*
  assign bick = clk24;
  assign smute = 1'b0;

  logic sign;

  assign sdti = (i2scnt == 8'hFE) ? sign : 1'b0;

  logic [7:0] i2scnt;
  logic [13:0] square;
  always @(negedge clk24) begin
    if(!exreset_n) begin
      i2scnt <= 8'hFF;
      lrck   <= 1'b1;
      square <= '0;
      sign   <= '0;
    end else begin
      if(i2scnt == 8'h01) lrck <= ~lrck;
      if(square == '0) sign <= ~sign;
      i2scnt    <= i2scnt - 8'h01;
      square    <= square - 14'h1;
    end
  end
   */
  logic [$bits(ab):1] addr_out, addr_in;
  logic [$bits(db)-1:0] data_out, data_in;

  assign irq2_n = 1'b1;
  assign irq4_n = 1'b1;
  assign expcl_n = 1'b1;

  logic card_is_master;
  // less ambiguous name
  wire data_dir_in = card_is_master | iddir;
  assign data_dir  = data_dir_in | !exreset_n;

  wire addr_dir_in = !card_is_master;
  assign addr_dir  = addr_dir_in | !exreset_n;

  // TODO: Mach-2p leaves this unconnected, which means it's pulled high
  assign exown_drv_n = 1'b1;
  // assign exown_drv_n = !card_is_master;

  assign fc = (card_is_master) ? 3'b101 : 3'b111;

  // tristate management
  // simple input, tristate output
  localparam SIMPLE_IN_TRI_OUT = 6'b1010_01;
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

  // ensure we can't accidentally select ourselves via a wayward DMA
  wire cardsel = !card_is_master && addr_in[23:4] == BASE_ADDRESS[23:4];

  logic [23:1] addr_out_reg;
  logic [15:0] data_out_reg;

  // Iverilog can't do bit select in always_comb
  wire reg_read_sel = addr_in[2];

  // data out selection
  always_comb begin
    if(card_is_master) begin
      data_out = data_out_reg;
    end else begin
      data_out = reg_read_sel ? data_out_reg : 16'hBEEF;
    end
  end

  enum logic [3:0] {IDLE,
                    SLAVE_READ,
                    SLAVE_WRITE,
                    SLAVE_WAIT,
                    MASTER_GRANT_WAIT0,
                    MASTER_GRANT_WAIT1,
                    MASTER_ADDRESS_WAIT,
                    MASTER_ADDRESS,
                    MASTER_DATA,
                    MASTER_WAIT}
       bus_fsm_state;

  wire as_n_sync;
  sync as_sync_gen(.clk, .d(as_n), .q(as_n_sync));

  wire ds_n_sync;
  sync ds_sync_gen(.clk, .d(lds_n & uds_n), .q(ds_n_sync));

  wire dtack_n_sync;
  sync dtack_sync_gen(.clk, .d(dtack_n), .q(dtack_n_sync));

  wire bg_n_sync;
  sync bg_sync_gen(.clk, .d(bg_n), .q(bg_n_sync));

  logic [1:0] command;

  assign addr_out = addr_out_reg;

  always_ff @(posedge clk) begin
    if(!exreset_n) begin
      command        <= '0;
      bus_fsm_state  <= IDLE;
      card_is_master <= 1'b0;
      dtack_drv_n    <= 1'b1;
      br_n           <= 1'b1;
      bgack_n        <= 1'b1;
      as_drv_n       <= 1'b1;
      lds_drv_n      <= 1'b1;
      uds_drv_n      <= 1'b1;
      rw_drv         <= 1'b1;
      xltr_oe_n      <= 1'b1;
    end else begin
      // bus FSM control
      case(bus_fsm_state)
        IDLE: begin
          // disable the data bus drivers by default
          xltr_oe_n <= 1'b1;
          if(cardsel & !as_n_sync) begin
            // activate the data bus drivers early
            xltr_oe_n <= 1'b0;
            // TODO: do we need to synchronize RW?
            // Icarus has an... interesting interpretation of the spec
            // surrounding ternary assignments of enums, so we just use a
            // conditional.
            // https://github.com/steveicarus/iverilog/issues/280
            if(rw) bus_fsm_state <= SLAVE_READ;
            else bus_fsm_state <= SLAVE_WRITE;
          end
        end
        SLAVE_READ: begin
          bus_fsm_state <= SLAVE_WAIT;
        end
        SLAVE_WRITE: begin
          // wait for byte strobe
          if(!ds_n_sync) begin
            // register write
            case(addr_in[2:1])
              2'h0: addr_out_reg[23:16] <= data_in[7:0];  // addr hi
              2'h1: addr_out_reg[15:1]  <= data_in[15:1]; // addr lo
              2'h2: data_out_reg        <= data_in;       // data
              2'h3: command             <= data_in[1:0];
            endcase
            bus_fsm_state <= SLAVE_WAIT;
          end
        end
        SLAVE_WAIT: begin
          dtack_drv_n <= 1'b0;
          // wait for AS deassertion
          if(as_n_sync) begin
            // now we can deassert DTACK and end the bus cycle
            dtack_drv_n <= 1'b1;
            xltr_oe_n   <= 1'b1;
            // if command was set, enter master mode
            if(command[0]) bus_fsm_state <= MASTER_GRANT_WAIT0;
            else bus_fsm_state <= IDLE;
          end
        end
        MASTER_GRANT_WAIT0: begin
          br_n     <= 1'b0;
          // TODO: we don't have BGACK as an input. YOLO
          if(!bg_n_sync & as_n_sync & dtack_n_sync) begin
            // acknowledge the bus grant, we now control the bus
            card_is_master <= 1'b1;
            bgack_n        <= 1'b0;
            bus_fsm_state  <= MASTER_GRANT_WAIT1;
          end
        end
        MASTER_GRANT_WAIT1: begin
          // wait for bg to deassert before proceeding
          br_n          <= 1'b1;
          if(bg_n_sync) begin
            // deassert the bus request and hold acknowledge until done
            xltr_oe_n     <= 1'b0;
            // HACK
            //as_drv_n      <= 1'b0;
            //rw_drv        <= command[1];
            // HACK
            rw_drv        <= 1'b1;
            bus_fsm_state <= MASTER_ADDRESS_WAIT;
            // TODO: drive later for write
            //lds_drv_n     <= 1'b0;
            //uds_drv_n     <= 1'b0;
          end
        end
        MASTER_ADDRESS_WAIT: begin
          // this is just here to give the level translators time to start up
          bus_fsm_state <= MASTER_ADDRESS;
        end
        MASTER_ADDRESS: begin
          bus_fsm_state <= MASTER_DATA;
          as_drv_n <= 1'b0;
        end
        MASTER_DATA: begin
          // wait for the slave to ACK the transfer
          // once that's happened, give up the bus
          lds_drv_n     <= 1'b0;
          uds_drv_n     <= 1'b0;
          if(!dtack_n_sync) begin
            if(command[1]) data_out_reg <= data_in;
            xltr_oe_n      <= 1'b1;
            as_drv_n       <= 1'b1;
            lds_drv_n      <= 1'b1;
            uds_drv_n      <= 1'b1;
            rw_drv         <= 1'b1;
            card_is_master <= 1'b0;
            bus_fsm_state  <= MASTER_WAIT;
          end
        end
        MASTER_WAIT: begin
          bgack_n <= 1'b1;
          command <= '0;
          // wait for transaction to finish
          // TODO: this isn't strictly necessary
          bus_fsm_state <= IDLE;
        end
      endcase
    end
  end

endmodule

module edge_detector(input wire clk,
                     input wire d,
                     output wire q);

  logic prev_d;
  assign q = d & ~prev_d;
  always_ff @(posedge clk) prev_d <= d;
endmodule

// 2 stage synchronizer
module sync(input wire clk,
            input wire d,
            output logic q);
  logic b;
  always_ff @(posedge clk) begin
    {q, b} <= {b, d};
  end;
endmodule

`default_nettype wire
