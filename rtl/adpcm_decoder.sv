`default_nettype none

// Algorithm adapted from a very old version of Sox, which in turn cites
// "PC Telephony - The complete guide to designing, building and programming
// systems using Dialogic and Related Hardware" by Bob Edgar

module adpcm_decoder(input wire clk24,
                     input wire rst24_n,
                     input wire [2:0] chan_idx,
                     input wire [3:0] nybble,
                     input wire clear,
                     input wire start,
                     input wire tag,
                     output logic [11:0] audio,
                     output logic valid,
                     output logic idle);

  // need to track clear signal for a cycle so it can make it past start
  logic clear_ff;
  // nybble lane "tag" for our current sample. As we always alternate, this
  // allows us to avoid re-decoding the same sample, which would mess up the
  // predictor state.
  logic tag_ff;

  // there aren't really useful names for these states so just use a counter
  // TODO: is there anything better than a number for these?
  logic [3:0] count;
  // sequencer-driven control signals
  wire rw_chan_step = count[0];
  wire read_step_tbl = count == 4'h2;
  wire neg = count == 4'h8;
  wire add_last = count == 4'h9;
  wire we = count == 4'hB || count == 4'hC;
  // For new samples, we can read from a known 0-entry and save resources.
  // BRAM address is smaller than data.
  wire force_zero = clear_ff && (count == 4'h0 || count == 4'h1);

  // main algorithm state
  logic [11:0] last;
  logic [5:0] step_idx;
  logic [3:0] code;
  logic [10:0] step;

  // The BRAM stores both the channel state and the ADPCM step LUT
  wire [7:0] raddr, waddr;
  wire [15:0] rdata, wdata;
  adpcm_ram adpcm_ram(.rclk(clk24),
                      .re(1'b1),
                      .raddr,
                      .rdata,
                      .wclk(clk24),
                      .we,
                      .waddr,
                      .wdata);

  logic [2:0] chan;
  assign raddr = read_step_tbl ? {2'h0, rdata[5:0]} :
                 force_zero ? 8'd49 : {4'h8, chan, rw_chan_step};
  assign waddr = {4'h8, chan, rw_chan_step};
  assign wdata = rw_chan_step ? {10'h0, step_idx} : {3'h0, tag_ff, last};
  assign audio = last;
  // output is valid earlier than we actually finish, this is mostly for TB
  assign idle = count == '1;


  wire [4:0] code_sum = {({2'b0, code[1:0]} + 4'd1), 1'b0};
  wire [4:0] code_to_adj = !code[2] ? 5'h1F : code_sum;
  logic [4:0] adj;

  // sums require 3 extra bits as we only saturate at the end
  logic [13:0] acc;
  wire [13:0] neg_mask = {14{neg}};
  wire [13:0] last_ext = {{2{last[11]}}, last};
  wire [13:0] step_ext = {3'h0, step}; // always positive
  wire [13:0] in_a = (acc ^ neg_mask);
  wire [13:0] in_b = neg ? 14'd1 : (add_last ? last_ext : step_ext);
  wire [13:0] adder = in_a + in_b;
  wire [10:0] lsr_step = {1'b0, step[10:1]};
  // overflow tracking for saturation to 12b
  wire v12 = acc[13:11] != '0 && acc[13:11] != '1;
  wire n = acc[13];

  // saturating math for audio output
  wire [11:0] acc_sat12 = !v12 ? acc[11:0] : (n ? 12'h800 : 12'h7FF);
  // saturating math for step
  wire [6:0] adj_ext = {{2{adj[4]}}, adj};
  wire [6:0] step_add = {1'b0, step_idx} + adj_ext;
  wire [5:0] step_sat = (step_add[6]) ? '0 :
             ((step_add > 7'd48) ? 6'd48 : step_add[5:0]);

  always_ff @(posedge clk24) begin
    if(!rst24_n) begin
      count <= '1;
      valid <= '0;
    end else begin
      // don't care about start being asserted mid-sequence
      valid <= '0;
      if(count != '1) begin
        count <= count + 4'd1;
      end
      case(count)
        4'h0: begin
          // BRAM last read
          adj <= code_to_adj;
        end
        4'h1: begin
          // BRAM step_idx read
          last <= rdata[11:0];
          // bail here if we don't actually want to decode
          if(!clear_ff && tag_ff == rdata[12]) begin
            valid <= 1'b1;
            count <= '1;
          end
        end
        4'h2: begin
          // BRAM step table read
          step_idx <= rdata[5:0];
        end
        4'h3: begin
          step <= rdata[10:0];
        end
        4'h4: begin
          step <= lsr_step;
          if(code[2]) acc <= adder;
        end
        4'h5: begin
          step <= lsr_step;
          if(code[1]) acc <= adder;
        end
        4'h6: begin
          step <= lsr_step;
          if(code[0]) acc <= adder;
        end
        4'h7: begin
          acc <= adder;
        end
        4'h8: begin
          // e = (code[3]) ? -e : e
          if(code[3]) acc <= adder;
        end
        4'h9: begin
          acc <= adder; // prev + diff
        end
        4'hA: begin
          // saturate on overflow
          last <= acc_sat12;
          step_idx <= step_sat;
          valid <= 1'b1;
        end
        4'hB: begin
          // write step_idx value to BRAM
          // output is now valid
        end
        4'hC: begin
          // write sample value to BRAM
          // move to idle
          count <= '1;
        end
        default: ; // keep lint happy
      endcase

      if(start) begin
        clear_ff <= clear;
        tag_ff <= tag;
        count <= '0;
        acc <= '0;
        code <= nybble[3:0];
        chan <= chan_idx;
      end
    end
  end
endmodule

`default_nettype wire
