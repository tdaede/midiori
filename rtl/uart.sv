`default_nettype none

module uart
  #(parameter int  CLK_FREQ=16000000,
    parameter int  BAUD_RATE=115200,
    parameter real MAX_PPM=0) // TODO: sensible default?
  (input wire       clk,
   input wire       reset_n,
   input wire [7:0] tx_data,
   input wire       tx_go,
   output logic     tx,
   output logic     tx_ack,
   output logic     tx_busy);

  localparam real FREQ_IN = CLK_FREQ;
  localparam real FREQ_OUT = BAUD_RATE;
  localparam int  DIVISOR  = CLK_FREQ/BAUD_RATE;
  generate if(DIVISOR <= 0) output_freq_too_high error(); endgenerate

  localparam real PPM = 1000000*((FREQ_IN/DIVISOR) - FREQ_OUT)/FREQ_OUT;
  generate if(PPM > MAX_PPM) max_ppm_exceeded error(); endgenerate

  localparam COUNT_WIDTH = $clog2(DIVISOR);
  logic [COUNT_WIDTH-1:0] tx_counter;
  wire tx_strobe = tx_counter == 0;

  localparam [COUNT_WIDTH-1:0] DIVMAX = COUNT_WIDTH'(DIVISOR - 1);

  enum logic [1:0] {IDLE, START, DATA, STOP} state, next_state;

  logic [2:0] cur_bit;
  logic [7:0] tx_latch;
  logic       next_tx;
  logic       latch_en, shift_en;

  assign tx_busy = state != IDLE;

  always @(*) begin
    next_state = state;
    tx_ack     = 1'b0;
    next_tx    = 1'b1;
    shift_en   = 1'b0;
    latch_en   = 1'b0;

    case(state)
      IDLE: begin
        tx_ack   = 1'b1;
        latch_en = 1'b0;
        shift_en = 1'b0;
        if(tx_go) begin
          latch_en  = 1'b1;
          next_state = START;
        end
      end
      START: begin
        next_tx = 1'b0;
        if(tx_strobe) begin
          next_state = DATA;
        end
      end
      DATA: begin
        next_tx = tx_latch[0];
        if(tx_strobe) begin
          shift_en = 1'b1;
          if(cur_bit == 3'h7) begin
            next_state = STOP;
          end
        end
      end
      STOP: begin
        next_tx = 1'b1;
        if(tx_strobe) begin
          next_state = IDLE;
        end
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if(!reset_n) begin
      tx_counter <= DIVMAX;
      tx         <= 1'b1;
      state      <= IDLE;
    end else begin
      // tx clock divider
      tx_counter <= (tx_strobe | latch_en) ? DIVMAX :
                    (tx_counter - COUNT_WIDTH'(1));
      state      <= next_state;
      tx         <= next_tx;

      if(latch_en) begin
        tx_latch <= tx_data;
        cur_bit  <= '0;
      end

      if(shift_en) begin
        cur_bit <= cur_bit + 3'd1;
        tx_latch <= {1'b0, tx_latch[7:1]};
      end
    end
  end

endmodule

`default_nettype wire
