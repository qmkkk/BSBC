// Copyright 2018 ETH Zurich and University of Bologna.
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License.  You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.

////////////////////////////////////////////////////////////////////////////////
// Engineer:       Matthias Baer - baermatt@student.ethz.ch                   //
//                                                                            //
// Additional contributions by:                                               //
//                 Igor Loi - igor.loi@unibo.it                               //
//                 Andreas Traber - atraber@student.ethz.ch                   //
//                 Michael Gautschi - gautschi@iis.ee.ethz.ch                 //
//                 Davide Schiavone - pschiavo@iis.ee.ethz.ch                 //
//                                                                            //
// Design Name:    ALU                                                        //
// Project Name:   RI5CY                                                      //
// Language:       SystemVerilog                                              //
//                                                                            //
// Description:    Arithmetic logic unit of the pipelined processor           //
//                                                                            //
////////////////////////////////////////////////////////////////////////////////

module cv32e40p_alu
  import cv32e40p_pkg::*;
(
    input logic               clk,
    input logic               rst_n,
    input logic               enable_i,
    input alu_opcode_e        operator_i,
    input logic        [31:0] operand_a_i,
    input logic        [31:0] operand_b_i,
    input logic        [31:0] operand_c_i,

    input logic [1:0] vector_mode_i,
    input logic [4:0] bmask_a_i,
    input logic [4:0] bmask_b_i,
    input logic [1:0] imm_vec_ext_i,

    input logic       is_clpx_i,
    input logic       is_subrot_i,
    input logic [1:0] clpx_shift_i,

    output logic [31:0] result_o,
    output logic        comparison_result_o,

    output logic ready_o,
    input  logic ex_ready_i,
    // R04: EX acceptance independent of alu_ready (loop-free backpressure gate)
    input  logic ex_accept_i,
    // R03: trap-entry pulse from controller (IRQ/exception), for inner-trap depth
    input  logic trap_enter_i,
    // B1
    input  logic abort_div_i,
    output logic div_busy_o,
    // BSBC: EX-current instruction PC + background-continuation start/end
    input  logic [31:0] pc_i,
    input  logic        bg_start_i,
    input  logic        bg_mret_i,
    input  logic        bg_xret_i,  // R12: dret/uret take the non-mret return path
    input  logic [31:0] mepc_i,
    // R12: EX instruction identity / divider accept / episode status, exported
    // so the trap decision in the controller is not keyed on "divider busy".
    output logic        div_in_ex_o,
    output logic        div_loaden_o,
    output logic        bg_active_o,
    // R12-residual: one-cycle pulse when a detach is accepted; the detached
    // DIV/REM has already been counted but will not retire (its execution is
    // aborted and re-executed after the trap return), so the minstret counter
    // is corrected by one.
    output logic        bg_detach_o
);

  logic [31:0] operand_a_rev;
  logic [31:0] operand_a_neg;
  logic [31:0] operand_a_neg_rev;

  assign operand_a_neg = ~operand_a_i;

  // bit reverse operand_a for left shifts and bit counting
  generate
    genvar k;
    for (k = 0; k < 32; k++) begin : gen_operand_a_rev
      assign operand_a_rev[k] = operand_a_i[31-k];
    end
  endgenerate

  // bit reverse operand_a_neg for left shifts and bit counting
  generate
    genvar m;
    for (m = 0; m < 32; m++) begin : gen_operand_a_neg_rev
      assign operand_a_neg_rev[m] = operand_a_neg[31-m];
    end
  endgenerate

  logic [31:0] operand_b_neg;

  assign operand_b_neg = ~operand_b_i;


  logic [ 5:0] div_shift;
  logic        div_valid;
  logic [31:0] bmask;

  //////////////////////////////////////////////////////////////////////////////////////////
  //   ____            _   _ _   _                      _      _       _     _            //
  //  |  _ \ __ _ _ __| |_(_) |_(_) ___  _ __   ___  __| |    / \   __| | __| | ___ _ __  //
  //  | |_) / _` | '__| __| | __| |/ _ \| '_ \ / _ \/ _` |   / _ \ / _` |/ _` |/ _ \ '__| //
  //  |  __/ (_| | |  | |_| | |_| | (_) | | | |  __/ (_| |  / ___ \ (_| | (_| |  __/ |    //
  //  |_|   \__,_|_|   \__|_|\__|_|\___/|_| |_|\___|\__,_| /_/   \_\__,_|\__,_|\___|_|    //
  //                                                                                      //
  //////////////////////////////////////////////////////////////////////////////////////////

  logic        adder_op_b_negate;
  logic [31:0] adder_op_a, adder_op_b;
  logic [35:0] adder_in_a, adder_in_b;
  logic [31:0] adder_result;
  logic [36:0] adder_result_expanded;


  assign adder_op_b_negate = (operator_i == ALU_SUB) || (operator_i == ALU_SUBR) ||
                             (operator_i == ALU_SUBU) || (operator_i == ALU_SUBUR) || is_subrot_i;

  // prepare operand a
  assign adder_op_a = (operator_i == ALU_ABS) ? operand_a_neg : (is_subrot_i ? {
    operand_b_i[15:0], operand_a_i[31:16]
  } : operand_a_i);

  // prepare operand b
  assign adder_op_b = adder_op_b_negate ? (is_subrot_i ? ~{
    operand_a_i[15:0], operand_b_i[31:16]
  } : operand_b_neg) : operand_b_i;

  // prepare carry
  always_comb begin
    adder_in_a[0]     = 1'b1;
    adder_in_a[8:1]   = adder_op_a[7:0];
    adder_in_a[9]     = 1'b1;
    adder_in_a[17:10] = adder_op_a[15:8];
    adder_in_a[18]    = 1'b1;
    adder_in_a[26:19] = adder_op_a[23:16];
    adder_in_a[27]    = 1'b1;
    adder_in_a[35:28] = adder_op_a[31:24];

    adder_in_b[0]     = 1'b0;
    adder_in_b[8:1]   = adder_op_b[7:0];
    adder_in_b[9]     = 1'b0;
    adder_in_b[17:10] = adder_op_b[15:8];
    adder_in_b[18]    = 1'b0;
    adder_in_b[26:19] = adder_op_b[23:16];
    adder_in_b[27]    = 1'b0;
    adder_in_b[35:28] = adder_op_b[31:24];

    if (adder_op_b_negate || (operator_i == ALU_ABS || operator_i == ALU_CLIP)) begin
      // special case for subtractions and absolute number calculations
      adder_in_b[0] = 1'b1;

      case (vector_mode_i)
        VEC_MODE16: begin
          adder_in_b[18] = 1'b1;
        end

        VEC_MODE8: begin
          adder_in_b[9]  = 1'b1;
          adder_in_b[18] = 1'b1;
          adder_in_b[27] = 1'b1;
        end
      endcase

    end else begin
      // take care of partitioning the adder for the addition case
      case (vector_mode_i)
        VEC_MODE16: begin
          adder_in_a[18] = 1'b0;
        end

        VEC_MODE8: begin
          adder_in_a[9]  = 1'b0;
          adder_in_a[18] = 1'b0;
          adder_in_a[27] = 1'b0;
        end
      endcase
    end
  end

  // actual adder
  assign adder_result_expanded = $signed(adder_in_a) + $signed(adder_in_b);
  assign adder_result = {
    adder_result_expanded[35:28],
    adder_result_expanded[26:19],
    adder_result_expanded[17:10],
    adder_result_expanded[8:1]
  };


  // normalization stage
  logic [31:0] adder_round_value;
  logic [31:0] adder_round_result;

  assign adder_round_value  = ((operator_i == ALU_ADDR) || (operator_i == ALU_SUBR) ||
                               (operator_i == ALU_ADDUR) || (operator_i == ALU_SUBUR)) ?
                                {
    1'b0, bmask[31:1]
  } : '0;
  assign adder_round_result = adder_result + adder_round_value;


  ////////////////////////////////////////
  //  ____  _   _ ___ _____ _____       //
  // / ___|| | | |_ _|  ___|_   _|      //
  // \___ \| |_| || || |_    | |        //
  //  ___) |  _  || ||  _|   | |        //
  // |____/|_| |_|___|_|     |_|        //
  //                                    //
  ////////////////////////////////////////

  logic        shift_left;  // should we shift left
  logic        shift_use_round;
  logic        shift_arithmetic;

  logic [31:0] shift_amt_left;  // amount of shift, if to the left
  logic [31:0] shift_amt;  // amount of shift, to the right
  logic [31:0] shift_amt_int;  // amount of shift, used for the actual shifters
  logic [31:0] shift_amt_norm;  // amount of shift, used for normalization
  logic [31:0] shift_op_a;  // input of the shifter
  logic [31:0] shift_result;
  logic [31:0] shift_right_result;
  logic [31:0] shift_left_result;
  logic [15:0] clpx_shift_ex;

  // shifter is also used for preparing operand for division
  assign shift_amt = div_valid ? div_shift : operand_b_i;

  // by reversing the bits of the input, we also have to reverse the order of shift amounts
  always_comb begin
    case (vector_mode_i)
      VEC_MODE16: begin
        shift_amt_left[15:0]  = shift_amt[31:16];
        shift_amt_left[31:16] = shift_amt[15:0];
      end

      VEC_MODE8: begin
        shift_amt_left[7:0]   = shift_amt[31:24];
        shift_amt_left[15:8]  = shift_amt[23:16];
        shift_amt_left[23:16] = shift_amt[15:8];
        shift_amt_left[31:24] = shift_amt[7:0];
      end

      default: // VEC_MODE32
      begin
        shift_amt_left[31:0] = shift_amt[31:0];
      end
    endcase
  end

  // ALU_FL1 and ALU_CBL are used for the bit counting ops later
  assign shift_left = (operator_i == ALU_SLL) || (operator_i == ALU_BINS) ||
                      (operator_i == ALU_FL1) || (operator_i == ALU_CLB)  ||
                      (operator_i == ALU_DIV) || (operator_i == ALU_DIVU) ||
                      (operator_i == ALU_REM) || (operator_i == ALU_REMU) ||
                      (operator_i == ALU_BREV);

  assign shift_use_round = (operator_i == ALU_ADD)   || (operator_i == ALU_SUB)   ||
                           (operator_i == ALU_ADDR)  || (operator_i == ALU_SUBR)  ||
                           (operator_i == ALU_ADDU)  || (operator_i == ALU_SUBU)  ||
                           (operator_i == ALU_ADDUR) || (operator_i == ALU_SUBUR);

  assign shift_arithmetic = (operator_i == ALU_SRA)  || (operator_i == ALU_BEXT) ||
                            (operator_i == ALU_ADD)  || (operator_i == ALU_SUB)  ||
                            (operator_i == ALU_ADDR) || (operator_i == ALU_SUBR);

  // choose the bit reversed or the normal input for shift operand a
  assign shift_op_a    = shift_left ? operand_a_rev :
                          (shift_use_round ? adder_round_result : operand_a_i);
  assign shift_amt_int = shift_use_round ? shift_amt_norm :
                          (shift_left ? shift_amt_left : shift_amt);

  assign shift_amt_norm = is_clpx_i ? {clpx_shift_ex, clpx_shift_ex} : {4{3'b000, bmask_b_i}};

  assign clpx_shift_ex = $unsigned(clpx_shift_i);

  // right shifts, we let the synthesizer optimize this
  logic [63:0] shift_op_a_32;

  assign shift_op_a_32 = (operator_i == ALU_ROR) ? {
        shift_op_a, shift_op_a
      } : $signed(
          {{32{shift_arithmetic & shift_op_a[31]}}, shift_op_a}
      );

  always_comb begin
    case (vector_mode_i)
      VEC_MODE16: begin
        shift_right_result[31:16] = $signed(
            {shift_arithmetic & shift_op_a[31], shift_op_a[31:16]}
        ) >>> shift_amt_int[19:16];
        shift_right_result[15:0] = $signed(
            {shift_arithmetic & shift_op_a[15], shift_op_a[15:0]}
        ) >>> shift_amt_int[3:0];
      end

      VEC_MODE8: begin
        shift_right_result[31:24] = $signed(
            {shift_arithmetic & shift_op_a[31], shift_op_a[31:24]}
        ) >>> shift_amt_int[26:24];
        shift_right_result[23:16] = $signed(
            {shift_arithmetic & shift_op_a[23], shift_op_a[23:16]}
        ) >>> shift_amt_int[18:16];
        shift_right_result[15:8] = $signed(
            {shift_arithmetic & shift_op_a[15], shift_op_a[15:8]}
        ) >>> shift_amt_int[10:8];
        shift_right_result[7:0] = $signed(
            {shift_arithmetic & shift_op_a[7], shift_op_a[7:0]}
        ) >>> shift_amt_int[2:0];
      end

      default: // VEC_MODE32
      begin
        shift_right_result = shift_op_a_32 >> shift_amt_int[4:0];
      end
    endcase
    ;  // case (vec_mode_i)
  end

  // bit reverse the shift_right_result for left shifts
  genvar j;
  generate
    for (j = 0; j < 32; j++) begin : gen_shift_left_result
      assign shift_left_result[j] = shift_right_result[31-j];
    end
  endgenerate

  assign shift_result = shift_left ? shift_left_result : shift_right_result;


  //////////////////////////////////////////////////////////////////
  //   ____ ___  __  __ ____   _    ____  ___ ____   ___  _   _   //
  //  / ___/ _ \|  \/  |  _ \ / \  |  _ \|_ _/ ___| / _ \| \ | |  //
  // | |  | | | | |\/| | |_) / _ \ | |_) || |\___ \| | | |  \| |  //
  // | |__| |_| | |  | |  __/ ___ \|  _ < | | ___) | |_| | |\  |  //
  //  \____\___/|_|  |_|_| /_/   \_\_| \_\___|____/ \___/|_| \_|  //
  //                                                              //
  //////////////////////////////////////////////////////////////////

  logic [ 3:0] is_equal;
  logic [ 3:0] is_greater;  // handles both signed and unsigned forms

  // 8-bit vector comparisons, basic building blocks
  logic [ 3:0] cmp_signed;
  logic [ 3:0] is_equal_vec;
  logic [ 3:0] is_greater_vec;
  logic [31:0] operand_b_eq;
  logic        is_equal_clip;


  //second == comparator for CLIP instructions
  always_comb begin
    operand_b_eq = operand_b_neg;
    if (operator_i == ALU_CLIPU) operand_b_eq = '0;
    else operand_b_eq = operand_b_neg;
  end
  assign is_equal_clip = operand_a_i == operand_b_eq;

  always_comb begin
    cmp_signed = 4'b0;

    unique case (operator_i)
      ALU_GTS,
      ALU_GES,
      ALU_LTS,
      ALU_LES,
      ALU_SLTS,
      ALU_SLETS,
      ALU_MIN,
      ALU_MAX,
      ALU_ABS,
      ALU_CLIP,
      ALU_CLIPU: begin
        case (vector_mode_i)
          VEC_MODE8:  cmp_signed[3:0] = 4'b1111;
          VEC_MODE16: cmp_signed[3:0] = 4'b1010;
          default:    cmp_signed[3:0] = 4'b1000;
        endcase
      end

      default: ;
    endcase
  end

  // generate vector equal and greater than signals, cmp_signed decides if the
  // comparison is done signed or unsigned
  genvar i;
  generate
    for (i = 0; i < 4; i++) begin : gen_is_vec
      assign is_equal_vec[i] = (operand_a_i[8*i+7:8*i] == operand_b_i[8*i+7:i*8]);
      assign is_greater_vec[i] = $signed(
          {operand_a_i[8*i+7] & cmp_signed[i], operand_a_i[8*i+7:8*i]}
      ) > $signed(
          {operand_b_i[8*i+7] & cmp_signed[i], operand_b_i[8*i+7:i*8]}
      );
    end
  endgenerate

  // generate the real equal and greater than signals that take the vector
  // mode into account
  always_comb begin
    // 32-bit mode
    is_equal[3:0] = {4{is_equal_vec[3] & is_equal_vec[2] & is_equal_vec[1] & is_equal_vec[0]}};
    is_greater[3:0] = {4{is_greater_vec[3] | (is_equal_vec[3] & (is_greater_vec[2]
                                            | (is_equal_vec[2] & (is_greater_vec[1]
                                             | (is_equal_vec[1] & (is_greater_vec[0]))))))}};

    case (vector_mode_i)
      VEC_MODE16: begin
        is_equal[1:0]   = {2{is_equal_vec[0] & is_equal_vec[1]}};
        is_equal[3:2]   = {2{is_equal_vec[2] & is_equal_vec[3]}};
        is_greater[1:0] = {2{is_greater_vec[1] | (is_equal_vec[1] & is_greater_vec[0])}};
        is_greater[3:2] = {2{is_greater_vec[3] | (is_equal_vec[3] & is_greater_vec[2])}};
      end

      VEC_MODE8: begin
        is_equal[3:0]   = is_equal_vec[3:0];
        is_greater[3:0] = is_greater_vec[3:0];
      end

      default: ;  // see default assignment
    endcase
  end

  // generate comparison result
  logic [3:0] cmp_result;

  always_comb begin
    cmp_result = is_equal;
    unique case (operator_i)
      ALU_EQ:                                 cmp_result = is_equal;
      ALU_NE:                                 cmp_result = ~is_equal;
      ALU_GTS, ALU_GTU:                       cmp_result = is_greater;
      ALU_GES, ALU_GEU:                       cmp_result = is_greater | is_equal;
      ALU_LTS, ALU_SLTS, ALU_LTU, ALU_SLTU:   cmp_result = ~(is_greater | is_equal);
      ALU_SLETS, ALU_SLETU, ALU_LES, ALU_LEU: cmp_result = ~is_greater;
      default:                                ;
    endcase
  end

  assign comparison_result_o = cmp_result[3];


  // min/max/abs handling
  logic [31:0] result_minmax;
  logic [ 3:0] sel_minmax;
  logic        do_min;
  logic [31:0] minmax_b;

  assign minmax_b = (operator_i == ALU_ABS) ? adder_result : operand_b_i;

  assign do_min   = (operator_i == ALU_MIN)  || (operator_i == ALU_MINU) ||
                    (operator_i == ALU_CLIP) || (operator_i == ALU_CLIPU);

  assign sel_minmax[3:0] = is_greater ^ {4{do_min}};

  assign result_minmax[31:24] = (sel_minmax[3] == 1'b1) ? operand_a_i[31:24] : minmax_b[31:24];
  assign result_minmax[23:16] = (sel_minmax[2] == 1'b1) ? operand_a_i[23:16] : minmax_b[23:16];
  assign result_minmax[15:8] = (sel_minmax[1] == 1'b1) ? operand_a_i[15:8] : minmax_b[15:8];
  assign result_minmax[7:0] = (sel_minmax[0] == 1'b1) ? operand_a_i[7:0] : minmax_b[7:0];

  //////////////////////////////////////////////////
  // Clip
  //////////////////////////////////////////////////
  logic [31:0] clip_result;  // result of clip and clip

  always_comb begin
    clip_result = result_minmax;
    if (operator_i == ALU_CLIPU) begin
      if (operand_a_i[31] || is_equal_clip) begin
        clip_result = '0;
      end else begin
        clip_result = result_minmax;
      end
    end else begin
      //CLIP
      if (adder_result_expanded[36] || is_equal_clip) begin
        clip_result = operand_b_neg;
      end else begin
        clip_result = result_minmax;
      end
    end

  end

  //////////////////////////////////////////////////
  //  ____  _   _ _   _ _____ _____ _     _____   //
  // / ___|| | | | | | |  ___|  ___| |   | ____|  //
  // \___ \| |_| | | | | |_  | |_  | |   |  _|    //
  //  ___) |  _  | |_| |  _| |  _| | |___| |___   //
  // |____/|_| |_|\___/|_|   |_|   |_____|_____|  //
  //                                              //
  //////////////////////////////////////////////////

  logic [3:0][1:0] shuffle_byte_sel;  // select byte in register: 31:24, 23:16, 15:8, 7:0
  logic [3:0]      shuffle_reg_sel;  // select register: rD/rS2 or rS1
  logic [1:0]      shuffle_reg1_sel;  // select register rD or rS2 for next stage
  logic [1:0]      shuffle_reg0_sel;
  logic [3:0]      shuffle_through;

  logic [31:0] shuffle_r1, shuffle_r0;
  logic [31:0] shuffle_r1_in, shuffle_r0_in;
  logic [31:0] shuffle_result;
  logic [31:0] pack_result;


  always_comb begin
    shuffle_reg_sel  = '0;
    shuffle_reg1_sel = 2'b01;
    shuffle_reg0_sel = 2'b10;
    shuffle_through  = '1;

    unique case (operator_i)
      ALU_EXT, ALU_EXTS: begin
        if (operator_i == ALU_EXTS) shuffle_reg1_sel = 2'b11;

        if (vector_mode_i == VEC_MODE8) begin
          shuffle_reg_sel[3:1] = 3'b111;
          shuffle_reg_sel[0]   = 1'b0;
        end else begin
          shuffle_reg_sel[3:2] = 2'b11;
          shuffle_reg_sel[1:0] = 2'b00;
        end
      end

      ALU_PCKLO: begin
        shuffle_reg1_sel = 2'b00;

        if (vector_mode_i == VEC_MODE8) begin
          shuffle_through = 4'b0011;
          shuffle_reg_sel = 4'b0001;
        end else begin
          shuffle_reg_sel = 4'b0011;
        end
      end

      ALU_PCKHI: begin
        shuffle_reg1_sel = 2'b00;

        if (vector_mode_i == VEC_MODE8) begin
          shuffle_through = 4'b1100;
          shuffle_reg_sel = 4'b0100;
        end else begin
          shuffle_reg_sel = 4'b0011;
        end
      end

      ALU_SHUF2: begin
        unique case (vector_mode_i)
          VEC_MODE8: begin
            shuffle_reg_sel[3] = ~operand_b_i[26];
            shuffle_reg_sel[2] = ~operand_b_i[18];
            shuffle_reg_sel[1] = ~operand_b_i[10];
            shuffle_reg_sel[0] = ~operand_b_i[2];
          end

          VEC_MODE16: begin
            shuffle_reg_sel[3] = ~operand_b_i[17];
            shuffle_reg_sel[2] = ~operand_b_i[17];
            shuffle_reg_sel[1] = ~operand_b_i[1];
            shuffle_reg_sel[0] = ~operand_b_i[1];
          end
          default: ;
        endcase
      end

      ALU_INS: begin
        unique case (vector_mode_i)
          VEC_MODE8: begin
            shuffle_reg0_sel = 2'b00;
            unique case (imm_vec_ext_i)
              2'b00: begin
                shuffle_reg_sel[3:0] = 4'b1110;
              end
              2'b01: begin
                shuffle_reg_sel[3:0] = 4'b1101;
              end
              2'b10: begin
                shuffle_reg_sel[3:0] = 4'b1011;
              end
              2'b11: begin
                shuffle_reg_sel[3:0] = 4'b0111;
              end
            endcase
          end
          VEC_MODE16: begin
            shuffle_reg0_sel   = 2'b01;
            shuffle_reg_sel[3] = ~imm_vec_ext_i[0];
            shuffle_reg_sel[2] = ~imm_vec_ext_i[0];
            shuffle_reg_sel[1] = imm_vec_ext_i[0];
            shuffle_reg_sel[0] = imm_vec_ext_i[0];
          end
          default: ;
        endcase
      end

      default: ;
    endcase
  end

  always_comb begin
    shuffle_byte_sel = '0;

    // byte selector
    unique case (operator_i)
      ALU_EXTS, ALU_EXT: begin
        unique case (vector_mode_i)
          VEC_MODE8: begin
            shuffle_byte_sel[3] = imm_vec_ext_i[1:0];
            shuffle_byte_sel[2] = imm_vec_ext_i[1:0];
            shuffle_byte_sel[1] = imm_vec_ext_i[1:0];
            shuffle_byte_sel[0] = imm_vec_ext_i[1:0];
          end

          VEC_MODE16: begin
            shuffle_byte_sel[3] = {imm_vec_ext_i[0], 1'b1};
            shuffle_byte_sel[2] = {imm_vec_ext_i[0], 1'b1};
            shuffle_byte_sel[1] = {imm_vec_ext_i[0], 1'b1};
            shuffle_byte_sel[0] = {imm_vec_ext_i[0], 1'b0};
          end

          default: ;
        endcase
      end

      ALU_PCKLO: begin
        unique case (vector_mode_i)
          VEC_MODE8: begin
            shuffle_byte_sel[3] = 2'b00;
            shuffle_byte_sel[2] = 2'b00;
            shuffle_byte_sel[1] = 2'b00;
            shuffle_byte_sel[0] = 2'b00;
          end

          VEC_MODE16: begin
            shuffle_byte_sel[3] = 2'b01;
            shuffle_byte_sel[2] = 2'b00;
            shuffle_byte_sel[1] = 2'b01;
            shuffle_byte_sel[0] = 2'b00;
          end

          default: ;
        endcase
      end

      ALU_PCKHI: begin
        unique case (vector_mode_i)
          VEC_MODE8: begin
            shuffle_byte_sel[3] = 2'b00;
            shuffle_byte_sel[2] = 2'b00;
            shuffle_byte_sel[1] = 2'b00;
            shuffle_byte_sel[0] = 2'b00;
          end

          VEC_MODE16: begin
            shuffle_byte_sel[3] = 2'b11;
            shuffle_byte_sel[2] = 2'b10;
            shuffle_byte_sel[1] = 2'b11;
            shuffle_byte_sel[0] = 2'b10;
          end

          default: ;
        endcase
      end

      ALU_SHUF2, ALU_SHUF: begin
        unique case (vector_mode_i)
          VEC_MODE8: begin
            shuffle_byte_sel[3] = operand_b_i[25:24];
            shuffle_byte_sel[2] = operand_b_i[17:16];
            shuffle_byte_sel[1] = operand_b_i[9:8];
            shuffle_byte_sel[0] = operand_b_i[1:0];
          end

          VEC_MODE16: begin
            shuffle_byte_sel[3] = {operand_b_i[16], 1'b1};
            shuffle_byte_sel[2] = {operand_b_i[16], 1'b0};
            shuffle_byte_sel[1] = {operand_b_i[0], 1'b1};
            shuffle_byte_sel[0] = {operand_b_i[0], 1'b0};
          end
          default: ;
        endcase
      end

      ALU_INS: begin
        shuffle_byte_sel[3] = 2'b11;
        shuffle_byte_sel[2] = 2'b10;
        shuffle_byte_sel[1] = 2'b01;
        shuffle_byte_sel[0] = 2'b00;
      end

      default: ;
    endcase
  end

  assign shuffle_r0_in = shuffle_reg0_sel[1] ?
                          operand_a_i :
                          (shuffle_reg0_sel[0] ? {2{operand_a_i[15:0]}} : {4{operand_a_i[7:0]}});

  assign shuffle_r1_in = shuffle_reg1_sel[1] ? {
    {8{operand_a_i[31]}}, {8{operand_a_i[23]}}, {8{operand_a_i[15]}}, {8{operand_a_i[7]}}
  } : (shuffle_reg1_sel[0] ? operand_c_i : operand_b_i);

  assign shuffle_r0[31:24] = shuffle_byte_sel[3][1] ?
                              (shuffle_byte_sel[3][0] ? shuffle_r0_in[31:24] : shuffle_r0_in[23:16]) :
                              (shuffle_byte_sel[3][0] ? shuffle_r0_in[15: 8] : shuffle_r0_in[ 7: 0]);
  assign shuffle_r0[23:16] = shuffle_byte_sel[2][1] ?
                              (shuffle_byte_sel[2][0] ? shuffle_r0_in[31:24] : shuffle_r0_in[23:16]) :
                              (shuffle_byte_sel[2][0] ? shuffle_r0_in[15: 8] : shuffle_r0_in[ 7: 0]);
  assign shuffle_r0[15: 8] = shuffle_byte_sel[1][1] ?
                              (shuffle_byte_sel[1][0] ? shuffle_r0_in[31:24] : shuffle_r0_in[23:16]) :
                              (shuffle_byte_sel[1][0] ? shuffle_r0_in[15: 8] : shuffle_r0_in[ 7: 0]);
  assign shuffle_r0[ 7: 0] = shuffle_byte_sel[0][1] ?
                              (shuffle_byte_sel[0][0] ? shuffle_r0_in[31:24] : shuffle_r0_in[23:16]) :
                              (shuffle_byte_sel[0][0] ? shuffle_r0_in[15: 8] : shuffle_r0_in[ 7: 0]);

  assign shuffle_r1[31:24] = shuffle_byte_sel[3][1] ?
                              (shuffle_byte_sel[3][0] ? shuffle_r1_in[31:24] : shuffle_r1_in[23:16]) :
                              (shuffle_byte_sel[3][0] ? shuffle_r1_in[15: 8] : shuffle_r1_in[ 7: 0]);
  assign shuffle_r1[23:16] = shuffle_byte_sel[2][1] ?
                              (shuffle_byte_sel[2][0] ? shuffle_r1_in[31:24] : shuffle_r1_in[23:16]) :
                              (shuffle_byte_sel[2][0] ? shuffle_r1_in[15: 8] : shuffle_r1_in[ 7: 0]);
  assign shuffle_r1[15: 8] = shuffle_byte_sel[1][1] ?
                              (shuffle_byte_sel[1][0] ? shuffle_r1_in[31:24] : shuffle_r1_in[23:16]) :
                              (shuffle_byte_sel[1][0] ? shuffle_r1_in[15: 8] : shuffle_r1_in[ 7: 0]);
  assign shuffle_r1[ 7: 0] = shuffle_byte_sel[0][1] ?
                              (shuffle_byte_sel[0][0] ? shuffle_r1_in[31:24] : shuffle_r1_in[23:16]) :
                              (shuffle_byte_sel[0][0] ? shuffle_r1_in[15: 8] : shuffle_r1_in[ 7: 0]);

  assign shuffle_result[31:24] = shuffle_reg_sel[3] ? shuffle_r1[31:24] : shuffle_r0[31:24];
  assign shuffle_result[23:16] = shuffle_reg_sel[2] ? shuffle_r1[23:16] : shuffle_r0[23:16];
  assign shuffle_result[15:8] = shuffle_reg_sel[1] ? shuffle_r1[15:8] : shuffle_r0[15:8];
  assign shuffle_result[7:0] = shuffle_reg_sel[0] ? shuffle_r1[7:0] : shuffle_r0[7:0];

  assign pack_result[31:24] = shuffle_through[3] ? shuffle_result[31:24] : operand_c_i[31:24];
  assign pack_result[23:16] = shuffle_through[2] ? shuffle_result[23:16] : operand_c_i[23:16];
  assign pack_result[15:8] = shuffle_through[1] ? shuffle_result[15:8] : operand_c_i[15:8];
  assign pack_result[7:0] = shuffle_through[0] ? shuffle_result[7:0] : operand_c_i[7:0];


  /////////////////////////////////////////////////////////////////////
  //   ____  _ _      ____                  _      ___               //
  //  | __ )(_) |_   / ___|___  _   _ _ __ | |_   / _ \ _ __  ___    //
  //  |  _ \| | __| | |   / _ \| | | | '_ \| __| | | | | '_ \/ __|   //
  //  | |_) | | |_  | |__| (_) | |_| | | | | |_  | |_| | |_) \__ \_  //
  //  |____/|_|\__|  \____\___/ \__,_|_| |_|\__|  \___/| .__/|___(_) //
  //                                                   |_|           //
  /////////////////////////////////////////////////////////////////////

  logic [31:0] ff_input;  // either op_a_i or its bit reversed version
  logic [ 5:0] cnt_result;  // population count
  logic [ 5:0] clb_result;  // count leading bits
  logic [ 4:0] ff1_result;  // holds the index of the first '1'
  logic        ff_no_one;  // if no ones are found
  logic [ 4:0] fl1_result;  // holds the index of the last '1'
  logic [ 5:0] bitop_result;  // result of all bitop operations muxed together

  cv32e40p_popcnt popcnt_i (
      .in_i    (operand_a_i),
      .result_o(cnt_result)
  );

  always_comb begin
    ff_input = '0;

    case (operator_i)
      ALU_FF1: ff_input = operand_a_i;

      ALU_DIVU, ALU_REMU, ALU_FL1: ff_input = operand_a_rev;

      ALU_DIV, ALU_REM, ALU_CLB: begin
        if (operand_a_i[31]) ff_input = operand_a_neg_rev;
        else ff_input = operand_a_rev;
      end
    endcase
  end

  cv32e40p_ff_one ff_one_i (
      .in_i       (ff_input),
      .first_one_o(ff1_result),
      .no_ones_o  (ff_no_one)
  );

  // special case if ff1_res is 0 (no 1 found), then we keep the 0
  // this is done in the result mux
  assign fl1_result = 5'd31 - ff1_result;
  assign clb_result = ff1_result - 5'd1;

  always_comb begin
    bitop_result = '0;
    case (operator_i)
      ALU_FF1: bitop_result = ff_no_one ? 6'd32 : {1'b0, ff1_result};
      ALU_FL1: bitop_result = ff_no_one ? 6'd32 : {1'b0, fl1_result};
      ALU_CNT: bitop_result = cnt_result;
      ALU_CLB: begin
        if (ff_no_one) begin
          if (operand_a_i[31]) bitop_result = 6'd31;
          else bitop_result = '0;
        end else begin
          bitop_result = clb_result;
        end
      end
      default: ;
    endcase
  end


  ////////////////////////////////////////////////
  //  ____  _ _     __  __             _        //
  // | __ )(_) |_  |  \/  | __ _ _ __ (_)_ __   //
  // |  _ \| | __| | |\/| |/ _` | '_ \| | '_ \  //
  // | |_) | | |_  | |  | | (_| | | | | | |_) | //
  // |____/|_|\__| |_|  |_|\__,_|_| |_|_| .__/  //
  //                                    |_|     //
  ////////////////////////////////////////////////

  logic extract_is_signed;
  logic extract_sign;
  logic [31:0] bmask_first, bmask_inv;
  logic [31:0] bextins_and;
  logic [31:0] bextins_result, bclr_result, bset_result;


  // construct bit mask for insert/extract/bclr/bset
  // bmask looks like this 00..0011..1100..00
  assign bmask_first       = {32'hFFFFFFFE} << bmask_a_i;
  assign bmask             = (~bmask_first) << bmask_b_i;
  assign bmask_inv         = ~bmask;

  assign bextins_and       = (operator_i == ALU_BINS) ? operand_c_i : {32{extract_sign}};

  assign extract_is_signed = (operator_i == ALU_BEXT);
  assign extract_sign      = extract_is_signed & shift_result[bmask_a_i];

  assign bextins_result    = (bmask & shift_result) | (bextins_and & bmask_inv);

  assign bclr_result       = operand_a_i & bmask_inv;
  assign bset_result       = operand_a_i | bmask;

  /////////////////////////////////////////////////////////////////////////////////
  //  ____ _____ _______     _____  ________      ________ _____   _____ ______  //
  // |  _ \_   _|__   __|   |  __ \|  ____\ \    / /  ____|  __ \ / ____|  ____| //
  // | |_) || |    | |______| |__) | |__   \ \  / /| |__  | |__) | (___ | |__    //
  // |  _ < | |    | |______|  _  /|  __|   \ \/ / |  __| |  _  / \___ \|  __|   //
  // | |_) || |_   | |      | | \ \| |____   \  /  | |____| | \ \ ____) | |____  //
  // |____/_____|  |_|      |_|  \_\______|   \/   |______|_|  \_\_____/|______| //
  //                                                                             //
  /////////////////////////////////////////////////////////////////////////////////

  logic [31:0] radix_2_rev;
  logic [31:0] radix_4_rev;
  logic [31:0] radix_8_rev;
  logic [31:0] reverse_result;
  logic [ 1:0] radix_mux_sel;

  assign radix_mux_sel = bmask_a_i[1:0];

  generate
    // radix-2 bit reverse
    for (j = 0; j < 32; j++) begin : gen_radix_2_rev
      assign radix_2_rev[j] = shift_result[31-j];
    end
    // radix-4 bit reverse
    for (j = 0; j < 16; j++) begin : gen_radix_4_rev
      assign radix_4_rev[2*j+1:2*j] = shift_result[31-j*2:31-j*2-1];
    end
    // radix-8 bit reverse
    for (j = 0; j < 10; j++) begin : gen_radix_8_rev
      assign radix_8_rev[3*j+2:3*j] = shift_result[31-j*3:31-j*3-2];
    end
    assign radix_8_rev[31:30] = 2'b0;
  endgenerate

  always_comb begin
    reverse_result = '0;

    unique case (radix_mux_sel)
      2'b00: reverse_result = radix_2_rev;
      2'b01: reverse_result = radix_4_rev;
      2'b10: reverse_result = radix_8_rev;

      default: reverse_result = radix_2_rev;
    endcase
  end

  ////////////////////////////////////////////////////
  //  ____ _____     __     __  ____  _____ __  __  //
  // |  _ \_ _\ \   / /    / / |  _ \| ____|  \/  | //
  // | | | | | \ \ / /    / /  | |_) |  _| | |\/| | //
  // | |_| | |  \ V /    / /   |  _ <| |___| |  | | //
  // |____/___|  \_/    /_/    |_| \_\_____|_|  |_| //
  //                                                //
  ////////////////////////////////////////////////////

  logic [31:0] result_div;
  logic        div_ready;
  logic        div_busy;
  logic        div_finish;
  logic [ 5:0] div_remain;
  logic        div_loaden;  // divider LoadEn: a request was accepted this cycle
  logic        div_signed;
  logic        div_op_a_signed;
  logic [ 5:0] div_shift_int;

  //////////////////////////////////////////////////////////////////////////
  // BSBC: single-FU background continuation + one-entry result retention
  //////////////////////////////////////////////////////////////////////////
  // Episode lifecycle (R12: explicit state; no loose flag combination).
  //
  //   BG_IDLE    : no detached episode.
  //   BG_RUN     : a trap detached the EX DIV/REM; the divider owns that work.
  //   BG_HOLD    : the background result was captured (bg_valid_q = 1) and the
  //                trap has not returned to bg_pc_q yet.
  //   BG_CONSUME : the trap returned to bg_pc_q; the first DIV/REM re-executed
  //                at that PC is the owner of the retained result.
  //
  // Teardown (invalidate / abandon / consume) is a single-cycle action, not a
  // holding state, because it has no waiting condition.
  typedef enum logic [1:0] {
    BG_IDLE    = 2'd0,
    BG_RUN     = 2'd1,
    BG_HOLD    = 2'd2,
    BG_CONSUME = 2'd3
  } bg_state_e;

  bg_state_e   bg_state_q, bg_state_d;
  logic [31:0] bg_pc_q, bg_pc_d;  // owner PC of the detached instruction
  logic [31:0] bg_result_q;       // retained payload
  // B2 (Golden Properties): original request identity (op type + operands),
  // captured at the detach-accept cycle for the equivalence check.
  logic [31:0] bg_op_a_q, bg_op_a_d;
  logic [31:0] bg_op_b_q, bg_op_b_d;
  logic [ 1:0] bg_op_q,   bg_op_d;
  logic        bg_req_mism;  // same-PC base-level request that is NOT equivalent
  logic        bg_valid_q, bg_valid_d;  // retained payload is valid
  logic [1:0]  bg_ntrap_q, bg_ntrap_d;  // 1 = the episode's own trap layer
  logic        bg_issue_q, bg_issue_d;  // divider took over the FG request
  logic        bg_same, bg_result_sel, bg_consume, bg_consume_armed;
  logic        bg_abandon_now, bg_stall, bg_wait, bg_issue, bg_rdy_force;
  // lifecycle events (single cycle)
  logic        bg_capture, bg_kill, bg_abort_stale;
  logic        bg_overflow_q;  // P0-1: registered depth-full trap arrival
  logic        bg_ret_outer, bg_ret_match, bg_ret_mism;
  logic        bg_overflow, bg_fault, bg_start_ok;
  localparam logic [1:0] BG_NTRAP_MAX = 2'd3;  // supported nesting above the episode
  localparam logic [5:0] BG_K = 6'd4;          // remaining-iteration threshold of the
                                               // drain window (NOT a cycle bound)
  // status aliases (also read by the R02-R04 unit benches)
  logic        bg_active_q, bg_after_mret_q;
  assign bg_active_q     = (bg_state_q != BG_IDLE);
  assign bg_after_mret_q = (bg_state_q == BG_CONSUME);

  assign div_signed = operator_i[0];

  assign div_op_a_signed = operand_a_i[31] & div_signed;

  assign div_shift_int = ff_no_one ? 6'd31 : clb_result;
  assign div_shift = div_shift_int + (div_op_a_signed ? 6'd0 : 6'd1);

  assign div_valid = enable_i & ((operator_i == ALU_DIV) || (operator_i == ALU_DIVU) ||
                     (operator_i == ALU_REM) || (operator_i == ALU_REMU));

  // inputs A and B are swapped
  cv32e40p_alu_div alu_div_i (
      .Clk_CI (clk),
      .Rst_RBI(rst_n),

      // input IF
      .OpA_DI      (operand_b_i),
      .OpB_DI      (shift_left_result),
      .OpBShift_DI (div_shift),
      .OpBIsZero_SI((cnt_result == 0)),

      .OpBSign_SI(div_op_a_signed),
      .OpCode_SI (operator_i[1:0]),

      .Res_DO(result_div),

      // Hand-Shake
      // InVld is suppressed while the retained result is being handed over, so
      // the consumer never re-enters the divider.
      .InVld_SI (div_valid & ~bg_consume_armed),
      .OutRdy_SI(ex_ready_i | bg_rdy_force),
      .OutVld_SO(div_ready),
      // B1 + BSBC
      .Abort_SI (bg_abort_stale),
      .Busy_SO  (div_busy),
      .Finish_SO    (div_finish),
      .Remaining_DO (div_remain),
      .LoadEn_SO    (div_loaden)
  );

  ////////////////////////////////////////////////////////
  //   ____                 _ _     __  __              //
  //  |  _ \ ___  ___ _   _| | |_  |  \/  |_   ___  __  //
  //  | |_) / _ \/ __| | | | | __| | |\/| | | | \ \/ /  //
  //  |  _ <  __/\__ \ |_| | | |_  | |  | | |_| |>  <   //
  //  |_| \_\___||___/\__,_|_|\__| |_|  |_|\__,_/_/\_\  //
  //                                                    //
  ////////////////////////////////////////////////////////

  always_comb begin
    result_o = '0;

    unique case (operator_i)
      // Standard Operations
      ALU_AND: result_o = operand_a_i & operand_b_i;
      ALU_OR:  result_o = operand_a_i | operand_b_i;
      ALU_XOR: result_o = operand_a_i ^ operand_b_i;

      // Shift Operations
      ALU_ADD, ALU_ADDR, ALU_ADDU, ALU_ADDUR,
      ALU_SUB, ALU_SUBR, ALU_SUBU, ALU_SUBUR,
      ALU_SLL,
      ALU_SRL, ALU_SRA,
      ALU_ROR:
      result_o = shift_result;

      // bit manipulation instructions
      ALU_BINS, ALU_BEXT, ALU_BEXTU: result_o = bextins_result;

      ALU_BCLR: result_o = bclr_result;
      ALU_BSET: result_o = bset_result;

      // Bit reverse instruction
      ALU_BREV: result_o = reverse_result;

      // pack and shuffle operations
      ALU_SHUF, ALU_SHUF2, ALU_PCKLO, ALU_PCKHI, ALU_EXT, ALU_EXTS, ALU_INS: result_o = pack_result;

      // Min/Max/Ins
      ALU_MIN, ALU_MINU, ALU_MAX, ALU_MAXU: result_o = result_minmax;

      //Abs/Cplxconj , ABS is used to do 0 - A for Cplxconj
      ALU_ABS: result_o = is_clpx_i ? {adder_result[31:16], operand_a_i[15:0]} : result_minmax;

      ALU_CLIP, ALU_CLIPU: result_o = clip_result;

      // Comparison Operations
      ALU_EQ, ALU_NE, ALU_GTU, ALU_GEU, ALU_LTU, ALU_LEU, ALU_GTS, ALU_GES, ALU_LTS, ALU_LES: begin
        result_o[31:24] = {8{cmp_result[3]}};
        result_o[23:16] = {8{cmp_result[2]}};
        result_o[15:8]  = {8{cmp_result[1]}};
        result_o[7:0]   = {8{cmp_result[0]}};
      end
      // Non-vector comparisons
      ALU_SLTS, ALU_SLTU, ALU_SLETS, ALU_SLETU: result_o = {31'b0, comparison_result_o};

      ALU_FF1, ALU_FL1, ALU_CLB, ALU_CNT: result_o = {26'h0, bitop_result[5:0]};

      // Division Unit Commands
      // R12: retained-data selection depends on identity + payload validity
      // only (never on EX acceptance), so backpressure can not expose the
      // divider's live result to the consumer.
      ALU_DIV, ALU_DIVU, ALU_REM, ALU_REMU: result_o = bg_result_sel ? bg_result_q : result_div;

      default: ;  // default case to suppress unique warning
    endcase
  end

  //////////////////////////////////////////////////////////////////////////
  // R12: detached-work flow control
  //////////////////////////////////////////////////////////////////////////
  // bg_same: the EX DIV/REM is the retained-result consumer: the trap has
  // returned to the detached instruction's PC and this is a DIV/REM at exactly
  // that PC inside the BG_CONSUME window.
  // B1 (final-round external review): the consume window belongs to the
  // ORIGINAL dynamic instance only at the base trap level.  A re-trap taken
  // before the owner DIV re-enters EX raises the depth counter; while it is
  // above the base level the current EX DIV/REM at the same PC is a NEW
  // request (e.g. the second ISR's own helper call) and must go through the
  // ordinary accept/wait path instead of consuming the retained payload.
  // B2: consume eligibility additionally requires the EX request to be
  // EQUIVALENT to the saved request (same op type and operand values).  A
  // non-equivalent same-PC request at the base trap level (bg_req_mism)
  // invalidates the episode and computes normally with the current operands.
  assign bg_same          = div_valid & bg_after_mret_q &
                            (bg_ntrap_q == 2'd1) & (pc_i == bg_pc_q) &
                            (operator_i[1:0] == bg_op_q) &
                            (operand_a_i == bg_op_a_q) &
                            (operand_b_i == bg_op_b_q);
  assign bg_req_mism      = div_valid & bg_after_mret_q &
                            (bg_ntrap_q == 2'd1) & (pc_i == bg_pc_q) &
                            ((operator_i[1:0] != bg_op_q) |
                             (operand_a_i != bg_op_a_q) |
                             (operand_b_i != bg_op_b_q));
  assign bg_consume_armed = bg_same & (bg_valid_q | div_finish);
  // slot release + result delivery happen only on real EX acceptance
  assign bg_consume       = bg_consume_armed & ex_accept_i;
  // data selection: pure function of identity + validity (BLOCKER-1 fix)
  assign bg_result_sel    = bg_same & bg_valid_q;
  // a foreground DIV/REM waits while the detached episode owns the divider
  assign bg_wait          = div_valid & bg_active_q & ~bg_same;
  // abandon the detached operation only while the divider still owns it
  // (bg_issue_q = 0) and its remaining work exceeds the threshold
  assign bg_abandon_now   = bg_wait & ~bg_issue_q & div_busy & (div_remain > BG_K);
  // stall the foreground EX while the detached operation holds the divider
  assign bg_stall         = bg_wait & ~bg_issue_q & (div_busy | div_finish);
  // the divider accepted the waiting foreground request
  assign bg_issue         = bg_wait & ~bg_issue_q & div_loaden;
  // let the FSM leave FINISH while a foreground request waits (its result was
  // captured into the retained entry in the same cycle)
  assign bg_rdy_force     = bg_wait & ~bg_issue_q & div_finish;

  //////////////////////////////////////////////////////////////////////////
  // R12: lifecycle events and the single-cycle teardown actions
  //////////////////////////////////////////////////////////////////////////
  // start: only accepted when no episode is live and the divider actually
  // owns work for the EX DIV/REM (defence in depth: the controller masks
  // bg_start_o with ~bg_active_i and its detach term already includes
  // busy|LoadEn).  A presented-but-not-accepted detach must not create an
  // episode (GR2/GR6).
  assign bg_start_ok  = bg_start_i & (bg_state_q == BG_IDLE) &
                        (div_busy | div_loaden);
  // outer (non-inner) return: the last mret of the trap sequence that owns the
  // episode.  Inner returns only decrement the depth counter.
  assign bg_ret_outer = bg_mret_i & bg_active_q & (bg_ntrap_q <= 2'd1);
  assign bg_ret_match = bg_ret_outer & (mepc_i == bg_pc_q);
  // P1-1: while the consume window is open, ANY return that does not
  // land on the owner PC invalidates the episode.  A trap taken after
  // the outer mret raises the trap-depth counter, so the redirecting
  // return is classified as an "inner" one and the outer-only check
  // would leave a valid slot with a foreign PC (stale-slot hazard).
  assign bg_ret_mism  = bg_mret_i & bg_active_q &
                        ((bg_ntrap_q <= 2'd1) | bg_after_mret_q) &
                        (mepc_i != bg_pc_q);
  // fail-safe: nesting beyond the supported depth is never silently saturated,
  // the episode is torn down instead (the instruction is re-executed normally).
  // P0-1: the tear-down (and the divider Abort it commands) is driven from a
  // registered copy of this condition.  trap_enter_i is combinational from the
  // controller, whose trap decision depends on ex_valid -> alu_ready ->
  // div_ready -> Abort_SI; using the live signal here closed a combinational
  // loop through the divider (Verilator UNOPTFLAT on bg_abort_stale).  The
  // episode is torn down one cycle later; during that cycle the state is
  // RUN/HOLD (never CONSUME, whose depth counter is 1), so no consume or
  // architectural commit can happen in between.
  assign bg_overflow   = bg_overflow_q & bg_active_q & (bg_ntrap_q == BG_NTRAP_MAX);
  always_ff @(posedge clk, negedge rst_n) begin : BSBC_OVERFLOW
    if (~rst_n) bg_overflow_q <= 1'b0;
    else        bg_overflow_q <= trap_enter_i & bg_active_q &
                                 (bg_ntrap_q == BG_NTRAP_MAX);
  end
  // fail-safe: dret/uret are not part of the mret bookkeeping
  assign bg_fault     = bg_xret_i & bg_active_q;
  assign bg_kill      = bg_ret_mism | bg_overflow | bg_fault | bg_abandon_now |
                        bg_consume | bg_req_mism;
  // B2-late (external acceptance): a kill that tears the episode down while
  // the divider is STILL computing the detached request must also terminate
  // that stale computation (single-divider ownership).  The divider's Abort
  // path discards the in-flight division and, if a new EX request is already
  // waiting (InVld), accepts it immediately (LoadEn -> DIVIDE) so that the
  // pipeline can only ever commit that new operation's own result.  The
  // consume release needs no abort (its result is captured/delivered); an
  // operation already taken over by the foreground (bg_issue_q) must complete
  // instead of being killed.  div_finish is included because a kill during
  // FINISH would otherwise leave the old result exposed to the next EX
  // handshake after the episode goes IDLE.
  assign bg_abort_stale = (bg_kill & ~bg_consume) & ~bg_issue_q &
                          (div_busy | div_finish);

  //////////////////////////////////////////////////////////////////////////
  // R12: episode next-state (single combinational priority list; every
  // register has exactly one driver)
  //////////////////////////////////////////////////////////////////////////
  always_comb begin : p_bsbc_next
    bg_state_d = bg_state_q;
    bg_pc_d    = bg_pc_q;
    bg_valid_d = bg_valid_q;
    bg_ntrap_d = bg_ntrap_q;
    bg_issue_d = bg_issue_q;
    bg_op_a_d  = bg_op_a_q;  // B2: default-hold the request identity
    bg_op_b_d  = bg_op_b_q;
    bg_op_d    = bg_op_q;
    bg_capture = 1'b0;

    // divider issue tracking: the foreground request was accepted
    if (bg_issue) begin
      bg_issue_d = 1'b1;
    end else if (~div_valid) begin
      bg_issue_d = 1'b0;
    end

    // the detached operation produced its result
    if (bg_active_q & div_finish & ~bg_valid_q & ~bg_consume & ~bg_kill) begin
      bg_capture = 1'b1;
    end

    // trap-depth bookkeeping (architectural traps only; debug entry is
    // excluded at the controller, dret/uret are handled by bg_fault)
    if (trap_enter_i & bg_active_q & ~bg_kill & (bg_ntrap_q != BG_NTRAP_MAX)) begin
      bg_ntrap_d = bg_ntrap_q + 2'd1;
    end
    if (bg_mret_i & bg_active_q & (bg_ntrap_q > 2'd1) & ~bg_kill) begin
      // subtract from the already-updated next value so that a simultaneous
      // trap entry and inner return cancel out (order independent)
      bg_ntrap_d = bg_ntrap_d - 2'd1;
    end

    // state transitions, in priority order
    if (bg_start_ok) begin
      bg_state_d = BG_RUN;
      bg_pc_d    = pc_i;
      bg_valid_d = 1'b0;
      bg_ntrap_d = 2'd1;
      bg_issue_d = 1'b0;
      bg_op_a_d  = operand_a_i;   // B2: capture the original request identity
      bg_op_b_d  = operand_b_i;
      bg_op_d    = operator_i[1:0];
    end else if (bg_kill) begin
      bg_state_d = BG_IDLE;
      bg_valid_d = 1'b0;
      bg_ntrap_d = 2'd0;
      bg_pc_d    = '0;   // GR15: no stale owner PC in IDLE
      bg_issue_d = 1'b0; // GR15: no stale takeover flag in IDLE
      bg_op_a_d  = '0;   // GR15: no stale request identity in IDLE
      bg_op_b_d  = '0;
      bg_op_d    = 2'b0;
    end else if (bg_ret_match) begin
      bg_state_d = BG_CONSUME;
    end else if (bg_capture) begin
      bg_state_d = (bg_state_q == BG_RUN) ? BG_HOLD : bg_state_q;
    end
  end

  always_ff @(posedge clk, negedge rst_n) begin : BSBC_BG
    if (~rst_n) begin
      bg_state_q  <= BG_IDLE;
      bg_pc_q     <= '0;
      bg_result_q <= '0;
      bg_valid_q  <= 1'b0;
      bg_ntrap_q  <= 2'd0;
      bg_issue_q  <= 1'b0;
      bg_op_a_q   <= '0;
      bg_op_b_q   <= '0;
      bg_op_q     <= 2'b0;
    end else begin
      bg_state_q  <= bg_state_d;
      bg_pc_q     <= bg_pc_d;
      // GR15: a killed episode leaves no stale payload behind (bg_valid_q
      // already gates use; this removes the physical residue as well).
      bg_result_q <= bg_capture ? result_div : (bg_kill ? 32'b0 : bg_result_q);
      bg_valid_q  <= bg_capture ? 1'b1 : bg_valid_d;
      bg_ntrap_q  <= bg_ntrap_d;
      bg_issue_q  <= bg_issue_d;
      bg_op_a_q   <= bg_op_a_d;
      bg_op_b_q   <= bg_op_b_d;
      bg_op_q     <= bg_op_d;
    end
  end

  //////////////////////////////////////////////////////////////////////////
  // R12: EX ready / handshake and exported status
  //////////////////////////////////////////////////////////////////////////
  // stall the foreground EX while the detached operation owns the divider;
  // the abort cycle forces ready so that the aborted instruction is ejected
  assign ready_o = bg_stall ? 1'b0 : (div_ready | (bg_active_q & ~div_valid) | abort_div_i);

  assign div_busy_o   = div_busy;
  assign div_in_ex_o  = div_valid;
  assign div_loaden_o = div_loaden;
  assign bg_active_o  = bg_active_q;
  assign bg_detach_o  = bg_start_ok;


`ifdef CV32E40P_ASSERT_ON
  // ------------------------------------------------------------------
  // BSBC Golden-Property assertions (P1-P22 evidence chain; Verilator/SVA)
  // These pin the mechanisms' key invariants on every cycle.
  // ------------------------------------------------------------------
  // P2/P6/P11: consume eligibility requires base-level identity AND request
  // equivalence (op type + operands); a non-equivalent request is never a
  // consumer and never selects the payload.
  a_gp_same_equiv: assert property (@(posedge clk) disable iff (!rst_n)
      bg_same |-> (bg_ntrap_q == 2'd1) && (bg_after_mret_q) &&
                 (operator_i[1:0] == bg_op_q) &&
                 (operand_a_i == bg_op_a_q) && (operand_b_i == bg_op_b_q));
  a_gp_reqmism_no_consume: assert property (@(posedge clk) disable iff (!rst_n)
      bg_req_mism |-> !bg_consume_armed);
  a_gp_reqmism_no_sel: assert property (@(posedge clk) disable iff (!rst_n)
      bg_req_mism |-> !bg_result_sel);
  // P6: armed requires identity + payload/finish; consume requires armed +
  // EX acceptance (commit gating).
  a_gp_armed: assert property (@(posedge clk) disable iff (!rst_n)
      bg_consume_armed |-> bg_same && (bg_valid_q || div_finish));
  a_gp_consume: assert property (@(posedge clk) disable iff (!rst_n)
      bg_consume |-> bg_consume_armed && ex_accept_i);
  a_gp_sel_valid: assert property (@(posedge clk) disable iff (!rst_n)
      bg_result_sel |-> bg_valid_q);
  // P5/P17: an IDLE episode carries no payload, depth, identity or takeover.
  a_gp_idle_clean: assert property (@(posedge clk) disable iff (!rst_n)
      (bg_state_q == BG_IDLE) |-> !bg_valid_q && (bg_ntrap_q == 2'd0) &&
                              (bg_issue_q == 1'b0));
  // P13: a non-equivalent base-level same-PC request invalidates the episode.
  a_gp_reqmism_kill: assert property (@(posedge clk) disable iff (!rst_n)
      bg_req_mism |-> bg_kill);
  // P14: the depth counter never exceeds the supported maximum.
  a_gp_depth_bound: assert property (@(posedge clk) disable iff (!rst_n)
      bg_ntrap_q <= BG_NTRAP_MAX);
  // B2-late: request mismatch while the divider still owns the detached
  // computation must abort it (single-divider ownership; P11/P20).
  a_gp_mismatch_aborts: assert property (@(posedge clk) disable iff (!rst_n)
      bg_req_mism & (div_busy | div_finish) & ~bg_issue_q |-> bg_abort_stale);
  // B2-late: the consume release never aborts the divider.
  a_gp_abort_not_consume: assert property (@(posedge clk) disable iff (!rst_n)
      bg_abort_stale |-> !bg_consume);
`endif
endmodule
