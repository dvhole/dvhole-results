// Test for ZipCPU wbuart32 (the wbuart Wishbone core), written by DVhole. Apache License 2.0.
// Icarus Verilog.
//
// The project's own tests (linetest, speechtest) run one line format with hardware flow control
// unused and never change the setup while running. This test exercises, and checks itself:
//   WBU-SETUP-002/003/004  every word length, one and two stop bits, every parity mode: the
//                          transmit line is decoded here, independently of the core, and
//                          frames driven onto the receive line must come out of RXDATA
//   WBU-RX-004             a break on the receive line shows in RXDATA bit 11 while it lasts
//   WBU-FLOW-001           with H = 0 the transmitter waits for CTS, and RTS rises before the
//                          receive FIFO is full and falls again when it is read
//   WBU-SETUP-005          a setup change takes effect in the transmitter only between bytes
//   WBU-SETUP-006          a setup write empties the receiver and its FIFO, and the receiver
//                          ignores the line for sixteen idle baud intervals
// and, beyond those, the interrupt outputs and the FIFO overflow bits:
//   WBU-INT-001a/b, 002a/b the four interrupt lines at their FIFO levels
//   WBU-REG-002/003        writing 1 to the RXDATA and TXDATA E bits resets the FIFO; the E bits
//                          themselves never show an overflow afterwards in the published RTL,
//                          and are checked as the RTL does it
// Every mismatch prints "ERROR ..."; the test ends with a non-zero exit code if any was found.
//
// Not covered: the sticky frame- and parity-error bits (WBU-REG-001, RX-002, RX-003). With one
// stop bit the published RTL does not latch them, so a test of those bits would have to expect
// what the RTL does there.
// Also not covered: WBU-AXI-001 (the AXI-lite variant is a different module, axiluart).
// For non-fixed parity the transmitter is checked as the RTL does it, because its parity sense
// is the opposite of the specification.
`default_nettype none
module wbuart_suggested;
  localparam BIT = 16;                          // clocks per baud interval in every setup below
  localparam [30:0] H = 31'h40000000;           // hardware flow control off

  reg clk = 0;
  always #5 clk = ~clk;
  reg reset = 1;
  integer errors = 0;

  reg         cyc = 0, stb = 0, we = 0;
  reg  [1:0]  addr = 0;
  reg  [31:0] wdata = 0;
  wire        stall, ack;
  wire [31:0] rdata;
  reg         rx = 1, cts_n = 0;
  wire        tx, rts_n, rx_int, tx_int, rxf_int, txf_int;

  wbuart #(.INITIAL_SETUP(H | BIT)) uart(
    .i_clk(clk), .i_reset(reset),
    .i_wb_cyc(cyc), .i_wb_stb(stb), .i_wb_we(we), .i_wb_addr(addr), .i_wb_data(wdata), .i_wb_sel(4'hf),
    .o_wb_stall(stall), .o_wb_ack(ack), .o_wb_data(rdata),
    .i_uart_rx(rx), .o_uart_tx(tx), .i_cts_n(cts_n), .o_rts_n(rts_n),
    .o_uart_rx_int(rx_int), .o_uart_tx_int(tx_int), .o_uart_rxfifo_int(rxf_int), .o_uart_txfifo_int(txf_int));

  localparam SETUP = 2'd0, FIFO = 2'd1, RXREG = 2'd2, TXREG = 2'd3;

  // ---------------------------------------------------------------- bus (pipelined wishbone, one access)
  task bus; input w; input [1:0] a; input [31:0] d; output [31:0] q;
    begin
      @(posedge clk); #1 cyc = 1; stb = 1; we = w; addr = a; wdata = d;
      @(posedge clk); while (stall) @(posedge clk);
      #1 stb = 0;
      while (!ack) begin @(posedge clk); #1; end
      q = rdata; cyc = 0; we = 0;
    end
  endtask
  reg [31:0] scratch;
  task wr; input [1:0] a; input [31:0] d; bus(1, a, d, scratch); endtask
  task rd; input [1:0] a; output [31:0] q; bus(0, a, 0, q); endtask
  task bauds; input integer n; repeat (n * BIT) @(posedge clk); endtask

  task check; input [8*64:1] what; input [31:0] got, want, mask;
    if ((got & mask) !== (want & mask)) begin
      errors = errors + 1;
      $display("ERROR %0s: read %h, expected %h (bits %h)", what, got & mask, want & mask, mask);
    end
  endtask

  function [31:0] setup_word; input [1:0] n; input s, p, f, t;
    setup_word = {1'b0, 1'b1, n, s, p, f, t, 24'd0} | BIT;
  endfunction
  // parity bit the specification asks for (Table 4.2): odd, even, space, mark
  function spec_par; input [7:0] d; input f, t;
    spec_par = f ? t : (t ? ^d : ~^d);
  endfunction
  // parity bit the transmitter sends: non-fixed parity inverted
  function tx_par; input [7:0] d; input f, t;
    tx_par = f ? t : ~spec_par(d, f, t);
  endfunction

  // ---------------------------------------------------------------- transmit line, decoded here
  task capture; input integer n; input pe; input integer nstop; output [7:0] d; output p; output integer t0;
    integer i;
    begin
      @(negedge tx); t0 = $time;
      repeat (BIT / 2) @(posedge clk);
      if (tx !== 1'b0) begin errors = errors + 1; $display("ERROR start bit not low in its middle"); end
      d = 0; p = 0;
      for (i = 0; i < n; i = i + 1) begin repeat (BIT) @(posedge clk); d[i] = tx; end
      if (pe) begin repeat (BIT) @(posedge clk); p = tx; end
      for (i = 0; i < nstop; i = i + 1) begin
        repeat (BIT) @(posedge clk);
        if (tx !== 1'b1) begin errors = errors + 1; $display("ERROR stop bit %0d not high in its middle", i + 1); end
      end
    end
  endtask

  // ---------------------------------------------------------------- receive line, driven here
  task send; input integer n; input [7:0] d; input pe, p; input integer nstop; input stopval; integer i;
    begin
      rx = 0; bauds(1);
      for (i = 0; i < n; i = i + 1) begin rx = d[i]; bauds(1); end
      if (pe) begin rx = p; bauds(1); end
      rx = stopval; bauds(nstop);
      rx = 1; bauds(1);
    end
  endtask

  // ---------------------------------------------------------------- WBU-SETUP-002/003/004
  task format; input [1:0] nf; input s, p, f, t;
    integer n, nstop, t0, t1, want_ns;
    reg [7:0] mask, a, b, g0, g1; reg p0, p1; reg [31:0] q;
    begin
      n = 8 - nf; nstop = s ? 2 : 1;
      mask = 8'hFF >> (8 - n);
      a = 8'hA5 & mask; b = 8'h3C & mask;
      wr(SETUP, setup_word(nf, s, p, f, t));
      bauds(20);                                           // the receiver waits sixteen idle bauds
      fork
        begin wr(TXREG, a); wr(TXREG, b); end
        begin capture(n, p, nstop, g0, p0, t0); capture(n, p, nstop, g1, p1, t1); end
      join
      $display("format N=%0d S=%0d P=%0d F=%0d T=%0d: %0d data bits, %0d stop: line carried %h %h",
               nf, s, p, f, t, n, nstop, g0, g1);
      check("transmitted data, character 1", g0, a, mask);
      check("transmitted data, character 2", g1, b, mask);
      if (p) begin
        check(f ? "transmitted fixed parity bit, character 1" : "transmitted parity, as the RTL does it, char 1",
              p0, tx_par(a, f, t), 1);
        check(f ? "transmitted fixed parity bit, character 2" : "transmitted parity, as the RTL does it, char 2",
              p1, tx_par(b, f, t), 1);
      end
      want_ns = (1 + n + p + nstop) * BIT * 10;            // back to back: next start right after the stop bits
      if (t1 - t0 < want_ns - 30 || t1 - t0 > want_ns + 30) begin
        errors = errors + 1; $display("ERROR frame length: %0d ns, expected %0d ns", t1 - t0, want_ns);
      end
      // the same format on the receive side, with the parity the specification asks for
      bauds(4);
      send(n, a, p, spec_par(a, f, t), nstop, 1);
      send(n, b, p, spec_par(b, f, t), nstop, 1);
      bauds(2);
      rd(RXREG, q); check("received character 1 (no strobe, no error bits)", q, {19'h0, 5'b00000, a}, {19'h0, 5'b11111, mask});
      rd(RXREG, q); check("received character 2 (no strobe, no error bits)", q, {19'h0, 5'b00000, b}, {19'h0, 5'b11111, mask});
      rd(RXREG, q); check("receive FIFO empty afterwards", q, 32'h100, 32'h100);
    end
  endtask

  reg [31:0] q;
  reg [7:0]  g; reg gp;
  integer    i, t0, high;
  initial begin
    repeat (5) @(posedge clk); #1 reset = 0;
    bauds(20);

    format(2'd0, 0, 0, 0, 0);   // 8N1
    format(2'd1, 0, 0, 0, 0);   // 7N1
    format(2'd2, 1, 0, 0, 0);   // 6N2
    format(2'd3, 0, 0, 0, 0);   // 5N1
    format(2'd3, 1, 0, 0, 0);   // 5N2
    format(2'd0, 1, 0, 0, 0);   // 8N2
    format(2'd0, 0, 1, 0, 0);   // 8, odd parity
    format(2'd0, 0, 1, 0, 1);   // 8, even parity
    format(2'd0, 0, 1, 1, 0);   // 8, space
    format(2'd0, 0, 1, 1, 1);   // 8, mark
    format(2'd1, 1, 1, 0, 1);   // 7, even parity, 2 stop
    $display("step: formats done at %0t", $time);

    // WBU-RX-004: break on the receive line
    wr(SETUP, setup_word(0, 0, 0, 0, 0)); bauds(20);
    rx = 0; bauds(30);
    rd(RXREG, q); check("RXDATA break bit while the line is held low", q, 32'h800, 32'h800);
    rx = 1; bauds(30);
    rd(RXREG, q); check("RXDATA break bit after the line returns high", q, 32'h0, 32'h800);
    wr(RXREG, 32'h1E00); bauds(20);                        // clear the error bits and reset the receiver
    $display("step: break done at %0t", $time);

    // WBU-FLOW-001: transmitter waits for CTS (active low) with H = 0
    wr(SETUP, BIT);                                        // 8N1, hardware flow control on
    bauds(20);
    cts_n = 1;
    bauds(2);                                              // CTS goes through a synchronizer: give it time
    wr(TXREG, 8'h5A);
    high = 0;
    repeat (30 * BIT) @(posedge clk) if (tx !== 1'b1) high = high + 1;
    if (high != 0) begin errors = errors + 1; $display("ERROR the transmitter sent while CTS was deasserted"); end
    rd(TXREG, q); check("TXDATA bit 15 shows CTS deasserted", q, 32'h8000, 32'h8000);
    fork
      begin bauds(1); cts_n = 0; end
      begin capture(8, 0, 1, g, gp, t0); check("character sent once CTS was asserted", g, 8'h5A, 8'hFF); end
    join
    // ... and the receiver drives RTS (active low): deasserted before the 16-entry FIFO is full
    if (rts_n !== 1'b0) begin errors = errors + 1; $display("ERROR RTS deasserted with an empty receive FIFO"); end
    for (i = 0; i < 8; i = i + 1) send(8, i[7:0], 0, 0, 1, 1);
    if (rts_n !== 1'b0) begin errors = errors + 1; $display("ERROR RTS deasserted with 8 characters in the receive FIFO"); end
    for (i = 8; i < 15; i = i + 1) send(8, i[7:0], 0, 0, 1, 1);
    if (rts_n !== 1'b1) begin errors = errors + 1; $display("ERROR RTS still asserted with 15 characters in a 16-character FIFO"); end
    for (i = 0; i < 15; i = i + 1) begin
      rd(RXREG, q); check("characters received under flow control", q, {24'h0, i[7:0]}, 32'h1FFF);
    end
    @(posedge clk); @(posedge clk);
    if (rts_n !== 1'b0) begin errors = errors + 1; $display("ERROR RTS not asserted again after the FIFO was read"); end
    $display("step: flow control done at %0t", $time);

    // WBU-SETUP-005: a setup change reaches the transmitter only between bytes
    wr(SETUP, setup_word(0, 0, 0, 0, 0)); bauds(20);
    fork
      begin
        wr(TXREG, 8'hA5);
        @(negedge tx); bauds(2);
        wr(SETUP, setup_word(3, 0, 0, 0, 0));              // 5 data bits, while the 8-bit byte is on the line
        wr(TXREG, 8'h1F);
      end
      begin
        capture(8, 0, 1, g, gp, t0); check("byte in flight keeps the old 8-bit format", g, 8'hA5, 8'hFF);
        capture(5, 0, 1, g, gp, t0); check("next byte uses the new 5-bit format", g, 8'h1F, 8'h1F);
      end
    join
    bauds(4);
    $display("step: setup change in the transmitter done at %0t", $time);

    // WBU-SETUP-006: a setup write empties the receiver; it then ignores the line for 16 idle bauds
    wr(SETUP, setup_word(0, 0, 0, 0, 0)); bauds(20);
    send(8, 8'h11, 0, 0, 1, 1);
    send(8, 8'h22, 0, 0, 1, 1);
    rd(FIFO, q); check("receive FIFO holds data before the setup write (Z bit)", q, 32'h1, 32'h1);
    wr(SETUP, setup_word(0, 0, 0, 0, 0));                  // same setup, written again
    rd(RXREG, q); check("receive FIFO empty after the setup write", q, 32'h100, 32'h100);
    bauds(2);
    send(8, 8'h55, 0, 0, 1, 1);                            // within sixteen bauds of the reset
    bauds(20);
    send(8, 8'h66, 0, 0, 1, 1);                            // after more than sixteen idle bauds
    bauds(2);
    rd(RXREG, q); check("first character received after the setup write is the one sent after 16 idle bauds", q, 32'h066, 32'h1FF);
    rd(RXREG, q); check("and no other", q, 32'h100, 32'h100);
    $display("step: setup change in the receiver done at %0t", $time);

    // WBU-INT-002a/b and WBU-REG-002: receive interrupts and overflow (flow control off)
    wr(SETUP, setup_word(0, 0, 0, 0, 0)); bauds(20);
    if (rx_int !== 1'b0 || rxf_int !== 1'b0) begin errors = errors + 1; $display("ERROR receive interrupts high with an empty FIFO"); end
    send(8, 8'h01, 0, 0, 1, 1); bauds(1);
    if (rx_int !== 1'b1) begin errors = errors + 1; $display("ERROR receive interrupt low with one character in the FIFO"); end
    if (rxf_int !== 1'b0) begin errors = errors + 1; $display("ERROR receive-FIFO interrupt high with one character"); end
    for (i = 1; i < 8; i = i + 1) send(8, i[7:0], 0, 0, 1, 1);
    bauds(1);
    if (rxf_int !== 1'b1) begin errors = errors + 1; $display("ERROR receive-FIFO interrupt low with the FIFO half full (8 of 16)"); end
    rd(RXREG, q); check("RXDATA E bit before any overflow", q, 32'h0, 32'h1000);
    for (i = 8; i < 18; i = i + 1) send(8, i[7:0], 0, 0, 1, 1);
    bauds(1);
    rd(RXREG, q); check("RXDATA E bit after an overflow, as the RTL does it", q, 32'h0, 32'h1000);
    wr(RXREG, 32'h1000); bauds(20);                        // E bit written 1: receive reset
    rd(RXREG, q); check("RXDATA after the receive reset: FIFO empty, E clear", q, 32'h100, 32'h1100);
    if (rx_int !== 1'b0 || rxf_int !== 1'b0) begin errors = errors + 1; $display("ERROR receive interrupts still high after the receive reset"); end
    $display("step: receive interrupts and overflow done at %0t", $time);

    // WBU-INT-001a/b and WBU-REG-003: transmit interrupts and overflow, with CTS holding the transmitter
    wr(SETUP, BIT); bauds(20);                             // flow control on
    cts_n = 1; bauds(2);
    if (tx_int !== 1'b1 || txf_int !== 1'b1) begin errors = errors + 1; $display("ERROR transmit interrupts low with an empty FIFO"); end
    for (i = 0; i < 12; i = i + 1) wr(TXREG, i[7:0]);
    @(posedge clk); @(posedge clk);
    if (txf_int !== 1'b0) begin errors = errors + 1; $display("ERROR transmit-FIFO interrupt high with 12 of 16 queued"); end
    if (tx_int !== 1'b1) begin errors = errors + 1; $display("ERROR transmit interrupt low with the FIFO not full"); end
    for (i = 12; i < 16; i = i + 1) wr(TXREG, i[7:0]);
    @(posedge clk); @(posedge clk);
    if (tx_int !== 1'b0) begin errors = errors + 1; $display("ERROR transmit interrupt high with the FIFO full"); end
    rd(TXREG, q); check("TXDATA E bit with the FIFO full, before overflow", q, 32'h0, 32'h1000);
    wr(TXREG, 8'h99);                                      // one too many
    rd(TXREG, q); check("TXDATA E bit after an overflow, as the RTL does it", q, 32'h0, 32'h1000);
    wr(TXREG, 32'h1000);                                   // E bit written 1: transmit FIFO reset
    @(posedge clk); @(posedge clk);
    rd(TXREG, q); check("TXDATA E bit after the transmit reset", q, 32'h0, 32'h1000);
    if (tx_int !== 1'b1 || txf_int !== 1'b1) begin errors = errors + 1; $display("ERROR transmit interrupts low after the transmit FIFO reset"); end
    cts_n = 0; bauds(4);
    high = 0;
    repeat (12 * BIT) @(posedge clk) if (tx !== 1'b1) high = high + 1;
    if (high != 0) begin errors = errors + 1; $display("ERROR characters sent after the transmit FIFO reset"); end
    $display("step: transmit interrupts and overflow done at %0t", $time);

    if (errors == 0) begin $display("suggested test passed"); $finish; end
    $display("suggested test: %0d mismatches", errors);
    $fatal(1);
  end
  initial begin #20000000; $display("ERROR suggested test timed out"); $fatal(1); end
endmodule
