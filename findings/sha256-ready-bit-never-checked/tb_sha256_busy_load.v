// Test for secworks SHA-256, written by DVhole. Apache License 2.0.
//
// Requirement (SHA-API-004): a new block can be loaded into the block registers while the core
// processes the previous one. The project's own testbench always waits before writing a block,
// so it never tries. This test hashes the NIST two-block messages (SHA-256 and SHA-224), writes
// the second block while the first one is being processed, and checks both digests against the
// NIST values. It waits for the ready bit of STATUS (bit 0) itself, as the specification says.
//
// It uses the top and instance names of the project's testbench (tb_sha256, dut). Every mismatch
// prints "ERROR ..."; the test ends with a non-zero exit code if any was found.
module tb_sha256;
  reg         clk = 0;
  always #5 clk = ~clk;
  reg         reset_n = 0, cs = 0, we = 0;
  reg  [7:0]  address = 0;
  reg  [31:0] write_data = 0;
  wire [31:0] read_data;
  wire        error;
  integer     errors = 0;

  sha256 dut(.clk(clk), .reset_n(reset_n), .cs(cs), .we(we), .address(address),
             .write_data(write_data), .read_data(read_data), .error(error));

  task wr; input [7:0] a; input [31:0] d;
    begin @(negedge clk); cs = 1; we = 1; address = a; write_data = d; @(negedge clk); cs = 0; we = 0; end
  endtask
  task rd; input [7:0] a; output [31:0] d;
    begin @(negedge clk); cs = 1; we = 0; address = a; #1 d = read_data; @(negedge clk); cs = 0; end
  endtask
  task write_block; input [511:0] b; integer i;
    for (i = 0; i < 16; i = i + 1) wr(8'h10 + i, b[511 - 32 * i -: 32]);
  endtask
  task read_digest; output [255:0] dg; reg [31:0] w; integer i;
    for (i = 0; i < 8; i = i + 1) begin rd(8'h20 + i, w); dg[255 - 32 * i -: 32] = w; end
  endtask
  // STATUS.ready is registered one clock after the core's, so give the command time first.
  task wait_ready; reg [31:0] s; begin repeat (4) @(posedge clk); s = 0; while (!s[0]) rd(8'h09, s); end endtask
  task busy; output b; reg [31:0] s; begin rd(8'h09, s); b = !s[0]; end endtask

  task check; input [8*48:1] what; input [255:0] got, want, mask;
    if ((got & mask) !== (want & mask)) begin
      errors = errors + 1;
      $display("ERROR %0s:\n      read     %h\n      expected %h", what, got & mask, want & mask);
    end
  endtask

  // NIST two-block message "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
  localparam [511:0] B0 = 512'h6162636462636465636465666465666765666768666768696768696A68696A6B696A6B6C6A6B6C6D6B6C6D6E6C6D6E6F6D6E6F706E6F70718000000000000000;
  localparam [511:0] B1 = 512'h000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001C0;
  localparam [255:0] H256_0 = 256'h85E655D6417A17953363376A624CDE5C76E09589CAC5F811CC4B32C1F20E533A;
  localparam [255:0] H256_1 = 256'h248D6A61D20638B8E5C026930C3E6039A33CE45964FF2167F6ECEDD419DB06C1;
  localparam [255:0] H224_0 = 256'h8250e65dbcf62f8466659c3333e5e91a10c8b7b0953927691f1419c200000000;
  localparam [255:0] H224_1 = 256'h75388b16512776cc5dba5da1fd890150b0c6455cb4f58b195252252500000000;
  localparam [255:0] ALL = {256{1'b1}};
  localparam [255:0] UPPER7 = {{224{1'b1}}, 32'h0};

  task two_blocks; input mode; input [255:0] h0, h1, mask;
    reg [255:0] dg; reg b;
    begin
      write_block(B0);
      wr(8'h08, {29'b0, mode, 2'b01});                  // init, mode (1 = SHA-256)
      repeat (4) @(posedge clk);
      busy(b);
      if (!b) begin errors = errors + 1; $display("ERROR core not busy after init"); end
      write_block(B1);                                  // the next block, while the first is processed
      busy(b);
      if (!b) begin errors = errors + 1; $display("ERROR the second block was not written while the core was busy"); end
      wait_ready;
      read_digest(dg);
      check(mode ? "SHA-256 digest of block 1, block 2 loaded meanwhile" : "SHA-224 digest of block 1, block 2 loaded meanwhile", dg, h0, mask);
      wr(8'h08, {29'b0, mode, 2'b10});                  // next
      wait_ready;
      read_digest(dg);
      check(mode ? "SHA-256 digest of both blocks" : "SHA-224 digest of both blocks", dg, h1, mask);
    end
  endtask

  initial begin
    repeat (4) @(posedge clk); reset_n = 1;
    two_blocks(1'b1, H256_0, H256_1, ALL);
    two_blocks(1'b0, H224_0, H224_1, UPPER7);           // SHA-224: the low word is not part of the digest
    if (errors == 0) begin $display("suggested test passed"); $finish; end
    $display("suggested test: %0d mismatches", errors);
    $fatal(1);
  end
  initial begin #500000; $display("ERROR suggested test timed out"); $fatal(1); end
endmodule
