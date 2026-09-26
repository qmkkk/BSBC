`timescale 1ns/1ps
// Negative probe 3 (harness self-check): a bench that prints a PASS-like
// marker and then $fatal must be reported as FAIL by the runner (exit code and
// fatal marker must win over any printed PASS).  This is the exact M2
// misjudgement scenario from the external review.
module tb_neg_printpass_fatal;
  initial begin
    $display("  PASS fake-oracle-marker");
    $display("NEG_VIOLATION_DETECTED (PASS printed but the bench is broken)");
    $fatal(1, "NEG_PRINTPASS_FATAL: marker followed by fatal must be FAIL");
  end
endmodule
