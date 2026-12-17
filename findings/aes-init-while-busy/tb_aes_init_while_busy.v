// Test for secworks AES, written by reqproof. Apache License 2.0.
//
// Requirement (AES-KEY-003): key expansion cannot run in parallel with block processing.
// The project's own testbench writes init only while the core is idle, so it never tries.
// This test writes init while a block is being enciphered and checks that the block still
// comes out right (NIST SP 800-38A ECB vector). It then checks that a proper init with the
// core idle works, for a 128-bit and a 256-bit key.
// Every mismatch prints "ERROR ..."; the test ends with a non-zero exit code if any was found.
module tb_aes;
  reg         clk = 0;
  always #5 clk = ~clk;
  reg         reset_n = 0, cs = 0, we = 0;
  reg  [7:0]  address = 0;
  reg  [31:0] write_data = 0;
  wire [31:0] read_data;
  integer     errors = 0;

  aes dut(.clk(clk), .reset_n(reset_n), .cs(cs), .we(we), .address(address),
          .write_data(write_data), .read_data(read_data));

  task wr; input [7:0] a; input [31:0] d;
    begin @(negedge clk); cs = 1; we = 1; address = a; write_data = d; @(negedge clk); cs = 0; we = 0; end
  endtask
  task rd; input [7:0] a; output [31:0] d;
    begin @(negedge clk); cs = 1; we = 0; address = a; #1 d = read_data; @(negedge clk); cs = 0; end
  endtask
  task write_key; input [255:0] k; integer i; for (i = 0; i < 8; i = i + 1) wr(8'h10 + i, k[255 - 32 * i -: 32]); endtask
  task write_block; input [127:0] b; integer i; for (i = 0; i < 4; i = i + 1) wr(8'h20 + i, b[127 - 32 * i -: 32]); endtask
  task read_result; output [127:0] r; reg [31:0] w; integer i;
    for (i = 0; i < 4; i = i + 1) begin rd(8'h30 + i, w); r[127 - 32 * i -: 32] = w; end
  endtask
  // STATUS.ready is registered one clock after the core's, so give the command time first.
  task wait_ready; reg [31:0] s; begin repeat (4) @(posedge clk); s = 0; while (!s[0]) rd(8'h09, s); end endtask

  task check; input [8*64:1] what; input [127:0] got, want;
    if (got !== want) begin errors = errors + 1; $display("ERROR %0s: read %h, expected %h", what, got, want); end
  endtask

  localparam [255:0] KEY128 = 256'h2b7e151628aed2a6abf7158809cf4f3c00000000000000000000000000000000;
  localparam [255:0] KEY256 = 256'h603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4;
  localparam [127:0] PT0 = 128'h6bc1bee22e409f96e93d7e117393172a;
  localparam [127:0] PT1 = 128'hae2d8a571e03ac9c9eb76fac45af8e51;
  localparam [127:0] CT128_0 = 128'h3ad77bb40d7a3660a89ecaf32466ef97;
  localparam [127:0] CT128_1 = 128'hf5d3d58503b9699de785895a96fdbaaf;
  localparam [127:0] CT256_0 = 128'hf3eed1bdb5d2a03c064b5a7e3db181f8;

  reg [127:0] r;
  reg [31:0]  s;
  initial begin
    repeat (4) @(posedge clk); reset_n = 1;
    wr(8'h0a, 32'h1);                                   // encipher, 128-bit key
    write_key(KEY128);
    wr(8'h08, 32'h1); wait_ready;                       // key expansion
    write_block(PT0);
    wr(8'h08, 32'h2);                                   // next: encipher PT0
    repeat (4) @(posedge clk);
    rd(8'h09, s);
    if (s[0]) begin errors = errors + 1; $display("ERROR core not busy after next"); end
    wr(8'h08, 32'h1);                                   // init while the block is processed
    wait_ready;
    read_result(r);
    if (r !== CT128_0) begin errors = errors + 1;
      $display("ERROR init written while the block was processed: block read %h, expected %h", r, CT128_0); end

    wr(8'h08, 32'h1); wait_ready;                       // a proper init, core idle: recovers
    write_block(PT1);
    wr(8'h08, 32'h2); wait_ready;
    read_result(r); check("next block after a proper init", r, CT128_1);
    write_key(KEY256);

    wr(8'h0a, 32'h3);                                   // encipher, 256-bit key
    wr(8'h08, 32'h1); wait_ready;                       // expand KEY256 now that the core is idle
    write_block(PT0);
    wr(8'h08, 32'h2); wait_ready;
    read_result(r); check("block with the new 256-bit key after a proper init", r, CT256_0);

    if (errors == 0) begin $display("test passed"); $finish; end
    $display("test: %0d mismatches", errors);
    $fatal(1);
  end
  initial begin #500000; $display("ERROR test timed out"); $fatal(1); end
endmodule
