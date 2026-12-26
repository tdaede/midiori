`default_nettype none

`include "ym3802regs.svh"

module midi(input wire         clk16,
            input wire         rst16_n,
            input wire [23:1]  ab,
            input wire         as_n,
            input wire         lds_n,
            input wire         rw,
            output wire        dtack,
            output logic [7:0] rdata,
            input wire [7:0]   wdata,
            output wire        sel,
            output wire        midi_out,
            output wire        irq_n,
            input wire         iack_n);

  // need to fake a version string for the dependency pass so we don't keep
  // regenerating it every time
`ifndef NO_VERSION
 `include "version_string.svh"
`else
  wire [31:0][7:0] VERSION_STRING = {8'h68, 8'h68, 8'h68, 8'h68, 8'h68,
                                     8'h68, 8'h68, 8'h68, 8'h68, 8'h68,
                                     8'h68, 8'h68, 8'h68, 8'h68, 8'h68,
                                     8'h68, 8'h68, 8'h68, 8'h68, 8'h68,
                                     8'h68, 8'h68, 8'h68, 8'h68, 8'h68,
                                     8'h68, 8'h68, 8'h68, 8'h68, 8'h68,
                                     8'h68, 8'h68};

`endif
  // chip select
  localparam logic [23:0] BASE_ADDR = 24'hEAFA00;
  wire addr_match = ab[23:4] == BASE_ADDR[23:4];
  wire cs_async = !as_n & ~lds_n & (addr_match | ~iack_n);
  assign sel = cs_async;

  wire cs;
  sync cs_sync(.clk(clk16), .d(cs_async), .q(cs));

  enum {IDLE,
        ACCESS,
        WAIT0,
        WAIT1,
        WAIT2} midi_bus_state;

  logic [7:0] data_out_mux;
  always_ff @(posedge clk16) begin
    if(!rst16_n) begin
      midi_bus_state <= IDLE;
    end else begin
      case(midi_bus_state)
        IDLE: begin
          if(cs) begin
            midi_bus_state <= ACCESS;
          end
        end
        ACCESS: begin
          // do not strictly need to gate, but good discipline
          if(rw) rdata <= data_out_mux;
          midi_bus_state <= WAIT0;
        end
        WAIT0: begin
          if(!cs) begin
            midi_bus_state <= WAIT1;
          end
        end
        // cs_sync needs time to clear out
        WAIT1: begin
          midi_bus_state <= WAIT2;
        end
        WAIT2: begin
          midi_bus_state <= IDLE;
        end
      endcase
    end
  end

  logic brke;
  wire  uart_tx;
  assign midi_out = (brke) ? 1'b0 : uart_tx;

  // register state
  // TODO: move stuff around as needed
  logic       ic;
  logic [3:0] rgn;
  logic [2:0] ivo;
  logic       clkm;

  // encode the address and register group into a register number
  // registers 0-3 in each group always access group 0
  // To make things line up with the datasheet numbers as hex, we pad the
  // selector within the group with a leading 0 bit. This should hopefully get
  // blown away by synthesis.
  wire [3:0] reg_sel = {1'b0, ab[3:1]};
  wire [3:0] reg_grp = ab[3] ? rgn : 4'h0;
  wire [7:0] reg_num = {reg_grp, reg_sel};

  wire we_strobe = midi_bus_state == ACCESS && ~rw;

  // Handle RGR.ic writes separately since it manages system reset.
  initial ic = 1'b0;
  always @(posedge clk16) begin
    // external reset should clear the bit but it doesn't clear itself
    if (!rst16_n) begin
      ic <= '0;
    end else if(reg_num == `REG_RGR && we_strobe) begin
      ic <= wdata[7];
    end
  end

  wire do_ic = !rst16_n | ic;

  // some operations need a dividided clk
  // the assumption is the input clock is 1MHz but we're feeding in 16MHz,
  // so we divide by 16 first
  wire [6:0] midi_div;
  wire [6:0] midi_div_reload_val = {clkm, 6'h3F};
  wire       midi_div_reload     = midi_div == '0;
  wire       midi_clk_en         = midi_div_reload;
  midi_counter #(.WIDTH(7))
  midi_div_cnt(.clk(clk16),
               .rst_n(!do_ic),
               .clk_en(1'b1),
               .reload(midi_div_reload),
               .count(1'b1),
               .down(1'b1),
               .reload_val(midi_div_reload_val),
               .count_val(midi_div));

  wire tx_fifo_empty, tx_fifo_full;
  wire tx_fifo_rd, tx_fifo_wr;
  wire [7:0] tx_fifo_rdata, tx_fifo_wdata;
  wire tx_go, tx_ack, tx_busy;
  assign tx_go = tx_ack & ~tx_fifo_empty;
  assign tx_fifo_rd = tx_go;
  // TODO: what happens on the real chip if writing while full?
  assign tx_fifo_wr = we_strobe && reg_num == `REG_TDR && !tx_fifo_full;
  assign tx_fifo_wdata = wdata;
  midi_fifo #(.WIDTH(8), .DEPTH(16))
  tx_fifo(.clk(clk16), .rst_n(!do_ic),
          .empty(tx_fifo_empty), .full(tx_fifo_full),
          .read(tx_fifo_rd), .write(tx_fifo_wr),
          .rdata(tx_fifo_rdata), .wdata(tx_fifo_wdata));

  uart #(.CLK_FREQ(16000000),
         .BAUD_RATE(31250),
         .MAX_PPM(100))
  uart(.clk(clk16),
       .reset_n(!do_ic),
       .tx_data(tx_fifo_rdata),
       .tx_go(tx_go),
       .tx(uart_tx),
       .tx_ack(tx_ack),
       .tx_busy(tx_busy));

  logic gt_reload_req;
  logic mt_reload_req;
  logic cc_reload_req;
  logic [13:0] gtr;
  logic [13:0] mtr;
  logic [7:0]  gtrl;
  logic [7:0]  mtrl;
  logic [6:0]  ctr;
  logic [7:0]  ier;
  logic [3:0]  imr;

  logic [4:0]  version_index;

  // register write
  // spec says all registers are reset to 0
  always_ff @(posedge clk16) begin
    if(do_ic) begin
      rgn           <= '0;
      ier           <= '0;
      gtr           <= '0;
      mtr           <= '0;
      ctr           <= '0;
      gtrl          <= '0;
      mtrl          <= '0;
      gt_reload_req <= '0;
      mt_reload_req <= '0;
      cc_reload_req <= '0;
      brke          <= '0;
      ivo           <= '0;
      imr           <= 4'h2;  // TODO: verify
      clkm          <= 1'b1; // TODO: verify
    end else begin
      if(midi_clk_en) begin
        // if we happen to try to set the flop on this cycle, this will be
        // overridden later.
        gt_reload_req <= 1'b0;
        mt_reload_req <= 1'b0;
        cc_reload_req <= 1'b0;
      end
      if(we_strobe) begin
        case(reg_num)
          `REG_RGR: begin
            // ic handled elsewhere
            rgn <= wdata[3:0];
          end
          `REG_IOR: ivo <= wdata[7:5];
          `REG_IER: ier <= wdata;
          `REG_IMR: imr <= wdata[3:0];
          `REG_GTRL: gtrl <= wdata;
          `REG_GTRH: begin
            gt_reload_req <= wdata[7];
            gtr <= {wdata[5:0], gtrl};
          end
          `REG_MTRL: mtrl <= wdata;
          `REG_MTRH: begin
            mt_reload_req <= wdata[7];
            mtr <= {wdata[5:0], mtrl};
          end
          `REG_CCR: clkm <= wdata[1];
          `REG_CDR: begin
            cc_reload_req <= wdata[7];
            ctr <= wdata[6:0];
          end
          8'hF4: version_index[4:0] <= wdata[4:0];
          // Make lint happy
          default: ;
        endcase
      end
    end
  end

  logic [13:0] gt;
  wire gt_expired = gt == '0;
  wire gt_reload = gt_expired | gt_reload_req;
  midi_counter #(.WIDTH(14))
  general_timer(.clk(clk16),
                .rst_n(!do_ic),
                .clk_en(midi_clk_en), // TODO: verify
                .reload(gt_reload),
                .count(1'b1),
                .down(1'b1),
                .reload_val(gtr),
                .count_val(gt));

  wire [13:0] mt;
  wire        mt_expired = mt == '0 && mtr > 14'h1;
  wire        mt_reload  = mt_expired | mt_reload_req;
  midi_counter #(.WIDTH(14))
  mt_count(.clk(clk16),
           .rst_n(!do_ic),
           .clk_en(midi_clk_en),
           .reload(mt_reload),
           .count(1'b1),
           .down(1'b1),
           .reload_val(mtr),
           .count_val(mt));

  wire [6:0] cc;
  // this timer appears to decrement, then check if 0
  // to simulate this, we check if we're at 1 when decrementing
  wire       cc_expired = cc == 7'h1 && ctr != '0;
  wire       cc_reload  = (cc_expired & mt_expired) | cc_reload_req;
  midi_counter #(.WIDTH(7))
  cc_count(.clk(clk16),
           .rst_n(!do_ic),
           .clk_en(midi_clk_en),
           .reload(cc_reload),
           .count(mt_expired),
           .down(1'b1),
           .reload_val(ctr),
           .count_val(cc));

  // MIDI-clock detect unimplemented
  // TODO: the manual indicates these should actually be separate flops?
  wire set_irq1 = (imr[3] ? mt_reload : cc_reload) & midi_clk_en;

  // IRQ vectors
  logic [7:0] irq;
  logic       prev_tx_fifo_empty;
  wire        tx_fifo_empty_change =  tx_fifo_empty ^ prev_tx_fifo_empty;
  always @(posedge clk16) begin
    if(do_ic) begin
      irq <= 8'h40; // start with empty IRQ pending
    end else begin
      if(gt_expired && midi_clk_en) irq[7] <= 1'b1;
      if(tx_fifo_empty_change) irq[6] <= tx_fifo_empty;
      if(set_irq1) irq[1] <= 1'b1;
      if(we_strobe && reg_num == `REG_ICR) begin
        irq <= irq & ~wdata;
      end
    end
    prev_tx_fifo_empty <= tx_fifo_empty;
  end

  // IRQ prioritization
  wire [7:0] irq_masked = irq & ier;
  logic [3:0] highest_irq;
  always @(*) begin
    highest_irq = 4'b1000;
    for(int i = 0; i < 8; i = i + 1) begin
      if(irq_masked[i]) highest_irq = {1'b0, i[2:0]};
    end
  end

  // IRQ output
  assign irq_n = ~|irq_masked;

  wire [7:0] ivr = {ivo, highest_irq, 1'b0};
  // read data selection
  always @(*) begin
    if(~iack_n) begin
      // TODO: what does IMR.VM actually do???
      data_out_mux = imr[1] ? ivr : 8'h0;
    end else begin
      case(reg_num)
        `REG_IVR: data_out_mux = ivr;
        `REG_ISR: data_out_mux = irq;
        // TODO: what do these actually mean?
        `REG_TSR: data_out_mux = {tx_fifo_empty, ~tx_fifo_full,
                                  3'b000, 1'b0, 1'b0, tx_busy}; // TODO: IDL
        `REG_FSR: data_out_mux = 8'hA0; // TODO: stub
        `REG_EIR: data_out_mux = 8'hFF;
        8'hF5: data_out_mux = VERSION_STRING[version_index];
        default: data_out_mux = '0;
      endcase
    end
  end

  wire dtack_raw = midi_bus_state == WAIT0;
  assign dtack = dtack_raw & cs_async;
endmodule

`default_nettype wire
