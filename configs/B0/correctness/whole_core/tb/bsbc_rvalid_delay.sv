// ===========================================================================
// bsbc_rvalid_delay: deterministic data-response delay injector for the B1
// whole-core directed test (detach-cycle WB back-pressure).
//
// Delays the data OBI response as a {rvalid, rdata} PAIR by
// +bsbc_data_rvalid_delay cycles (1..15, default 8).  Delaying rvalid alone
// would make the core sample stale rdata, so the pair is shifted together.
// delay == 0 is a pure pass-through (stock behaviour).
//
// Testbench-only helper; not part of the DUT.
// ===========================================================================
module bsbc_rvalid_delay (
    input  logic        clk_i,
    input  logic        rst_ni,
    input  logic        in_valid,
    input  logic [31:0] in_rdata,
    output logic        out_valid,
    output logic [31:0] out_rdata
);
  localparam int unsigned MAXD = 15;
  localparam int unsigned WORD = 33;             // {valid, rdata}
  integer delay = 8;
  logic [WORD*MAXD-1:0] sh;

  initial begin
    if (!$value$plusargs("bsbc_data_rvalid_delay=%d", delay)) delay = 8;
    if (delay < 0) delay = 0;
    if (delay > MAXD) delay = MAXD;
    $display("BSBC_RVALID_DELAY: +bsbc_data_rvalid_delay=%0d", delay);
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) sh <= '0;
    else sh <= {sh[WORD*(MAXD-1)-1:0], in_valid, in_rdata};
  end

  logic [WORD-1:0] w;
  always_comb begin
    if (delay == 0) w = {in_valid, in_rdata};
    else w = sh[WORD*delay-1 -: WORD];
  end
  assign out_valid = w[WORD-1];
  assign out_rdata = w[WORD-2:0];
endmodule
