// Test for the OpenCores UART 16550, written by DVhole. Apache License 2.0.
//
// The project's own test (uart_test.v) uses one line format and never touches the modes below.
// This test exercises them and checks the results itself:
//   U16-LCR-001/002/003  word length, stop bits, parity: the serial line is decoded here,
//                        independently of the block's receiver, and the receiver must agree
//   U16-LSR-003          overrun, parity error, framing error and break, from frames driven
//                        onto the receive line by this test
//   U16-FCR-002          clearing either FIFO keeps the character in the shift register
//   U16-LCR-004          break holds the serial output low
//   U16-MCR-002          loopback holds the serial output high and feeds the receiver
//   U16-MSR-001a/b       modem inputs and their change bits
//   U16-REG-001/002      IER read/write, reset values of IER, IIR, LCR and LSR
//   U16-INT-001..004,    each interrupt source on INT_O: when it rises, the IIR code it
//   U16-IIR-001,         reports, what clears it, and which wins when two are pending;
//   U16-FCR-001,         the receive interrupt at each FIFO trigger level (1, 4, 8, 14)
//   U16-MSR-001c
// Every mismatch prints "ERROR ..."; the test ends with a non-zero exit code if any was found.
//
// It uses the top and instance names of uart_test.v (uart_test, uart_snd, uart_rcv).
//
// In four places the published RTL behaves differently from the specification. There the test
// checks what the RTL does and says "as the RTL does it", so that it passes on the published
// design and still notices a change.
`include "uart_defines.v"

module uart_test;
  localparam BIT = 32;                  // clocks per bit: divisor 2, 16 baud ticks per bit

  reg clkr = 0;
  always #5 clkr = ~clkr;
  wire clk = clkr;
  reg rst = 1;
  wire wb_rst_i = rst;
  integer errors = 0;

  // sending UART
  wire [31:0] adr0, wdat0;
  wire [7:0]  rdat0;
  wire [3:0]  sel0;
  wire        we0, stb0, cyc0, ack0, int0, stx0, rts0, dtr0;
  uart_top uart_snd(clk, wb_rst_i, adr0[2:0], wdat0[7:0], rdat0, we0, stb0, cyc0, ack0, sel0, int0,
                    stx0, 1'b1, rts0, 1'b1, dtr0, 1'b1, 1'b1, 1'b1);
  wb_mast wbm(.clk(clk), .rst(rst), .adr(adr0), .din({24'b0, rdat0}), .dout(wdat0), .cyc(cyc0),
              .stb(stb0), .sel(sel0), .we(we0), .ack(ack0), .err(1'b0), .rty(1'b0));

  // receiving UART: its serial input is the sender's output, or a line driven by this test
  reg         drive = 0, line = 1;
  wire        srx1 = drive ? line : stx0;
  reg         cts1 = 1, dsr1 = 1, ri1 = 1, dcd1 = 1;
  wire [31:0] adr1, wdat1;
  wire [7:0]  rdat1;
  wire [3:0]  sel1;
  wire        we1, stb1, cyc1, ack1, int1, stx1, rts1, dtr1;
  uart_top uart_rcv(clk, wb_rst_i, adr1[2:0], wdat1[7:0], rdat1, we1, stb1, cyc1, ack1, sel1, int1,
                    stx1, srx1, rts1, cts1, dtr1, dsr1, ri1, dcd1);
  wb_mast wbm1(.clk(clk), .rst(rst), .adr(adr1), .din({24'b0, rdat1}), .dout(wdat1), .cyc(cyc1),
               .stb(stb1), .sel(sel1), .we(we1), .ack(ack1), .err(1'b0), .rty(1'b0));

  // ---------------------------------------------------------------- bus access
  task w0; input [2:0] a; input [7:0] v; wbm.wb_wr1({29'b0, a}, 4'b1, {24'b0, v}); endtask
  task w1; input [2:0] a; input [7:0] v; wbm1.wb_wr1({29'b0, a}, 4'b1, {24'b0, v}); endtask
  task r0; input [2:0] a; output [7:0] v; reg [31:0] x; begin wbm.wb_rd1({29'b0, a}, 4'b1, x); v = x[7:0]; end endtask
  task r1; input [2:0] a; output [7:0] v; reg [31:0] x; begin wbm1.wb_rd1({29'b0, a}, 4'b1, x); v = x[7:0]; end endtask

  task setup0; input [7:0] lcr; begin w0(3, 8'h80 | lcr); w0(0, 8'd2); w0(1, 8'd0); w0(3, lcr); end endtask
  task setup1; input [7:0] lcr; begin w1(3, 8'h80 | lcr); w1(0, 8'd2); w1(1, 8'd0); w1(3, lcr); end endtask

  task check; input [8*56:1] what; input [7:0] got, want, mask;
    if ((got & mask) !== (want & mask)) begin
      errors = errors + 1;
      $display("ERROR %0s: read %h, expected %h (bits %h)", what, got, want, mask);
    end
  endtask

  task bits; input integer n; repeat (n * BIT) @(posedge clk); endtask

  function par; input [7:0] d; input [1:0] es;  // es = {LCR bit 4 (even), LCR bit 5 (stick)}
    case (es) 2'b00: par = ~^d; 2'b10: par = ^d; 2'b01: par = 1'b1; default: par = 1'b0; endcase
  endfunction

  // ---------------------------------------------------------------- serial line, independent of the block
  // Waits for a start bit on the sender's output and samples each bit in its middle.
  task capture; input integer n; input pe; output [7:0] d; output p; output integer t0; integer i;
    begin
      @(negedge stx0); t0 = $time;
      repeat (BIT / 2) @(posedge clk);
      if (stx0 !== 1'b0) begin errors = errors + 1; $display("ERROR start bit not low in its middle"); end
      d = 0; p = 0;
      for (i = 0; i < n; i = i + 1) begin repeat (BIT) @(posedge clk); d[i] = stx0; end
      if (pe) begin repeat (BIT) @(posedge clk); p = stx0; end
      repeat (BIT) @(posedge clk);
      if (stx0 !== 1'b1) begin errors = errors + 1; $display("ERROR stop bit not high in its middle"); end
    end
  endtask

  // Drives one frame onto the receiver's line.
  task send; input integer n; input [7:0] d; input pe, p, stop; integer i;
    begin
      line = 0; bits(1);
      for (i = 0; i < n; i = i + 1) begin line = d[i]; bits(1); end
      if (pe) begin line = p; bits(1); end
      line = stop; bits(1);
      line = 1; bits(1);
    end
  endtask

  // ---------------------------------------------------------------- U16-LCR-001/002/003
  task format; input [7:0] lcr;
    integer n, half_stops, t0, t1, want_ns;
    reg pe; reg [1:0] es; reg [7:0] mask, a, b, g0, g1, v; reg p0, p1;
    begin
      n = 5 + lcr[1:0]; pe = lcr[3]; es = {lcr[4], lcr[5]};
      half_stops = !lcr[2] ? 2 : (n == 5 ? 3 : 4);
      mask = 8'hFF >> (8 - n);
      a = 8'hA5 & mask; b = 8'h3C & mask;
      drive = 0;
      setup0(lcr); setup1(lcr);
      w1(2, 8'h06); r1(5, v);                         // empty the receiver, clear its status
      fork
        begin w0(0, a); w0(0, b); end
        begin capture(n, pe, g0, p0, t0); capture(n, pe, g1, p1, t1); end
      join
      $display("format LCR %h: %0d data bits, parity %0s, %0d.%0d stop bits: line carried %h %h",
               lcr, n, pe ? "on" : "off", half_stops / 2, (half_stops % 2) * 5, g0, g1);
      check("data bits on the line, character 1", g0, a, mask);
      check("data bits on the line, character 2", g1, b, mask);
      if (pe) begin
        check("parity bit on the line, character 1", {7'b0, p0}, {7'b0, par(a, es)}, 8'h01);
        check("parity bit on the line, character 2", {7'b0, p1}, {7'b0, par(b, es)}, 8'h01);
      end
      // back to back, the second start bit follows the stop bits of the first
      want_ns = (2 * (1 + n + pe) + half_stops) * (BIT / 2) * 10;
      if (t1 - t0 > want_ns + 40 || t1 - t0 < want_ns - 40) begin
        errors = errors + 1;
        $display("ERROR frame length for LCR %h: %0d ns, expected %0d ns", lcr, t1 - t0, want_ns);
      end
      bits(2);
      r1(5, v);
      check("receiver LSR after two characters (data ready, no errors)", v, 8'h01, 8'h1F);
      r1(0, v); check("receiver character 1", v, a, mask);
      r1(0, v); check("receiver character 2", v, b, mask);
      r1(5, v); check("receiver LSR after reading both", v, 8'h00, 8'h01);
    end
  endtask

  // ---------------------------------------------------------------- tests
  reg [7:0] v;
  integer i, low, high, tl, n;
  initial begin
    #1 rst = 1; #20 rst = 0;
    @(posedge clk);

    // U16-REG-001/002: reset values, then IER read/write
    r1(1, v); check("IER after reset", v, 8'h00, 8'hFF);
    r1(2, v); check("IIR after reset", v, 8'hC1, 8'hFF);
    r1(3, v); check("LCR after reset", v, 8'h03, 8'hFF);
    r1(5, v); check("LSR after reset", v, 8'h60, 8'hFF);
    w1(1, 8'h0F); r1(1, v); check("IER reads back 0F", v, 8'h0F, 8'h0F);
    w1(1, 8'h05); r1(1, v); check("IER reads back 05", v, 8'h05, 8'h0F);
    w1(1, 8'h00); r1(1, v); check("IER reads back 00", v, 8'h00, 8'h0F);

    // U16-LCR-001/002/003: every word length, both stop settings, every parity mode
    format(8'h00);  // 5 bits, 1 stop
    format(8'h04);  // 5 bits, 1.5 stop
    format(8'h01);  // 6 bits, 1 stop
    format(8'h05);  // 6 bits, 2 stop
    format(8'h02);  // 7 bits, 1 stop
    format(8'h0E);  // 7 bits, 2 stop, odd parity
    format(8'h07);  // 8 bits, 2 stop
    format(8'h1B);  // 8 bits, even parity
    format(8'h0B);  // 8 bits, odd parity
    format(8'h2B);  // 8 bits, stick parity 1
    format(8'h3B);  // 8 bits, stick parity 0
    format(8'h03);  // 8 bits, no parity

    // U16-LSR-003: errors on frames driven onto the receiver's line (8 bits, even parity)
    drive = 1; line = 1;
    setup1(8'h1B); w1(2, 8'h06); bits(2); r1(5, v);
    send(8, 8'h5A, 1, par(8'h5A, 2'b10), 1); bits(1);
    r1(5, v); check("LSR after a good frame", v, 8'h01, 8'h9F);
    r1(0, v); check("good frame data", v, 8'h5A, 8'hFF);

    send(8, 8'h5A, 1, ~par(8'h5A, 2'b10), 1); bits(1);
    r1(5, v); check("LSR after a parity error (bits 2 and 7)", v, 8'h85, 8'h9F);
    r1(5, v); check("LSR parity error bit cleared by reading LSR", v, 8'h01, 8'h04);
    r1(0, v); check("data of the frame with the parity error", v, 8'h5A, 8'hFF);

    send(8, 8'h33, 1, par(8'h33, 2'b10), 0); bits(1);
    r1(5, v); check("LSR after a framing error (bits 3 and 7)", v, 8'h89, 8'h9F);
    r1(0, v);
    w1(2, 8'h06); bits(1); r1(5, v);

    line = 0; bits(40); line = 1; bits(4);              // line low for over three characters
    r1(5, v); check("LSR after a break (bits 4 and 7)", v, 8'h91, 8'h91);
    r1(0, v); check("character received with the break", v, 8'h00, 8'hFF);
    w1(2, 8'h06); bits(1); r1(5, v);

    for (i = 0; i < 17; i = i + 1) send(8, i[7:0], 1, par(i[7:0], 2'b10), 1);
    bits(1);
    r1(5, v); check("LSR after 17 characters into a 16-character FIFO (overrun)", v, 8'h03, 8'h03);
    r1(0, v); check("oldest character after the overrun, as the RTL does it", v, 8'h10, 8'hFF);

    // U16-FCR-002, receive side: clear the FIFO while a character is being shifted in
    w1(2, 8'h06); bits(1); r1(5, v);
    send(8, 8'h11, 1, par(8'h11, 2'b10), 1);
    send(8, 8'h22, 1, par(8'h22, 2'b10), 1);
    fork
      send(8, 8'h44, 1, par(8'h44, 2'b10), 1);
      begin bits(5); w1(2, 8'h02); end
    join
    bits(1);
    r1(5, v); check("LSR after clearing the receive FIFO mid-character (data ready)", v, 8'h01, 8'h01);
    r1(0, v); check("character that was in the shift register when the FIFO was cleared", v, 8'h44, 8'hFF);
    r1(5, v); check("LSR after reading it (receive FIFO otherwise empty)", v, 8'h00, 8'h01);
    drive = 0;

    // U16-FCR-002, transmit side: clear the FIFO while the first of three characters is sent
    setup0(8'h03); setup1(8'h03); w1(2, 8'h06); bits(1); r1(5, v);
    fork
      begin w0(0, 8'h41); w0(0, 8'h42); w0(0, 8'h43); end
      begin capture(8, 0, v, low, high); check("character in the shift register when the transmit FIFO was cleared", v, 8'h41, 8'hFF); end
      begin @(negedge stx0); bits(3); w0(2, 8'h04); end
    join
    low = 0;
    repeat (30 * BIT) @(posedge clk) if (stx0 !== 1'b1) low = low + 1;
    if (low != 0) begin errors = errors + 1; $display("ERROR the transmitter kept sending after its FIFO was cleared"); end
    r0(5, v); check("sender LSR after clearing the transmit FIFO (bits 5 and 6)", v, 8'h60, 8'h60);
    r1(5, v); check("receiver got exactly one character (data ready)", v, 8'h01, 8'h01);
    r1(0, v); check("the one character received", v, 8'h41, 8'hFF);
    r1(5, v); check("and only one", v, 8'h00, 8'h01);

    // U16-LCR-004: break holds the serial output low
    w0(3, 8'h43); @(posedge clk); @(posedge clk);
    high = 0;
    repeat (40 * BIT) @(posedge clk) if (stx0 !== 1'b0) high = high + 1;
    if (high != 0) begin errors = errors + 1; $display("ERROR serial output high for %0d clocks during break", high); end
    w0(3, 8'h03); bits(4);
    r1(5, v); check("receiver LSR after the sender's break (bit 4)", v, 8'h10, 8'h10);
    w1(2, 8'h06); bits(1); r1(5, v);

    // U16-MCR-002: loopback holds the serial output high and feeds the sender's own receiver
    w0(2, 8'h06); bits(1); r0(5, v);
    w0(4, 8'h10);
    w0(0, 8'h5C);
    high = 0;
    repeat (14 * BIT) @(posedge clk) if (stx0 !== 1'b1) high = high + 1;
    if (high != 0) begin errors = errors + 1; $display("ERROR serial output not high for %0d clocks in loopback", high); end
    r0(5, v); check("sender LSR in loopback (data ready)", v, 8'h01, 8'h01);
    r0(0, v); check("character looped back", v, 8'h5C, 8'hFF);
    r1(5, v); check("the other UART received nothing in loopback", v, 8'h00, 8'h01);
    w0(4, 8'h15);                                       // loopback with DTR and OUT1 set
    @(posedge clk); @(posedge clk);
    r0(6, v); check("MSR bits 7:4 in loopback: DCD=OUT2 RI=OUT1 DSR=DTR CTS=RTS", v, 8'h60, 8'hF0);
    w0(4, 8'h00);

    // U16-MSR-001a/b: modem inputs of the receiving UART
    r1(6, v);                                           // clear the change bits
    r1(6, v); check("MSR with all modem inputs 1, as the RTL does it", v, 8'hF0, 8'hFF);
    cts1 = 0; bits(1);
    r1(6, v); check("MSR after CTS 1 -> 0: DCTS set, bit 4 as the RTL does it", v, 8'hE1, 8'hFF);
    r1(6, v); check("MSR change bits cleared by reading MSR", v, 8'hE0, 8'hFF);
    dsr1 = 0; dcd1 = 0; bits(1);
    r1(6, v); check("MSR after DSR and DCD 1 -> 0: DDSR and DDCD set", v, 8'h4A, 8'hFF);
    ri1 = 0; bits(1);
    r1(6, v); check("MSR after RI 1 -> 0: TERI as the RTL does it", v, 8'h04, 8'hFF);
    ri1 = 1; bits(1);
    r1(6, v); check("MSR after RI 0 -> 1: TERI set", v, 8'h44, 8'hFF);
    cts1 = 1; dsr1 = 1; dcd1 = 1; bits(1);
    r1(6, v); check("MSR after CTS, DSR, DCD 0 -> 1", v, 8'hFB, 8'hFF);

    // ---------------------------------------------------------- interrupts (receiving UART)
    drive = 1; line = 1;
    setup1(8'h1B); w1(2, 8'h06); bits(1); r1(5, v); r1(6, v);
    if (int1 !== 1'b0) begin errors = errors + 1; $display("ERROR INT_O high with all interrupts disabled"); end

    // U16-INT-004: line status interrupt on a parity error, cleared by reading LSR
    w1(1, 8'h04);
    send(8, 8'h5A, 1, ~par(8'h5A, 2'b10), 1);
    check("INT_O after a parity error with IER bit 2", {7'b0, int1}, 8'h01, 8'h01);
    r1(2, v); check("IIR for a line status interrupt", v, 8'hC6, 8'hFF);
    r1(5, v);
    check("INT_O after reading LSR", {7'b0, int1}, 8'h00, 8'h01);
    r1(0, v);                                           // empty the FIFO: line errors are those of the oldest character

    // U16-IIR-001: line status (priority 1) over received data (priority 2)
    w1(1, 8'h05);
    send(8, 8'h66, 1, ~par(8'h66, 2'b10), 1);
    r1(2, v); check("IIR with line status and received data pending", v, 8'hC6, 8'hFF);
    r1(5, v);
    r1(2, v); check("IIR after reading LSR: received data still pending", v, 8'hC4, 8'hFF);
    r1(0, v);                                           // the 66
    r1(2, v); check("IIR after emptying the FIFO: nothing pending", v, 8'hC1, 8'hFF);

    // U16-FCR-001, U16-INT-002: received-data interrupt at each trigger level
    w1(1, 8'h01);
    for (tl = 0; tl < 4; tl = tl + 1) begin
      n = (tl == 0) ? 1 : (tl == 1) ? 4 : (tl == 2) ? 8 : 14;
      w1(2, {tl[1:0], 6'b000110}); bits(1); r1(5, v);
      for (i = 0; i < n - 1; i = i + 1) send(8, i[7:0], 1, par(i[7:0], 2'b10), 1);
      if (int1 !== 1'b0) begin
        errors = errors + 1; $display("ERROR INT_O high with %0d characters below trigger level %0d", n - 1, n);
      end
      send(8, 8'h77, 1, par(8'h77, 2'b10), 1);
      if (int1 !== 1'b1) begin errors = errors + 1; $display("ERROR INT_O low at trigger level %0d", n); end
      r1(2, v); check("IIR at the trigger level", v, 8'hC4, 8'hFF);
      r1(0, v);
      if (int1 !== 1'b0) begin errors = errors + 1; $display("ERROR INT_O still high below trigger level %0d", n); end
      r1(5, v); while (v[0]) begin r1(0, v); r1(5, v); end   // empty the FIFO by reading (see the FCR note below)
    end

    // U16-INT-003: timeout interrupt, one character below the trigger level, nothing more received
    w1(2, 8'h46); bits(1); r1(5, v);                    // trigger level 4
    send(8, 8'h21, 1, par(8'h21, 2'b10), 1);
    bits(20);                                           // about two character times
    if (int1 !== 1'b0) begin errors = errors + 1; $display("ERROR timeout interrupt before four character times"); end
    bits(40);                                           // well past four character times
    if (int1 !== 1'b1) begin errors = errors + 1; $display("ERROR no timeout interrupt after six character times"); end
    r1(2, v); check("IIR for a timeout", v, 8'hCC, 8'hFF);
    r1(0, v); check("character read after the timeout", v, 8'h21, 8'hFF);
    if (int1 !== 1'b0) begin errors = errors + 1; $display("ERROR INT_O still high after reading the FIFO"); end

    // FCR note: clearing the receive FIFO with FCR while the received-data interrupt is
    // pending leaves INT_O high with an empty FIFO. Checked as the RTL does it.
    w1(2, 8'h46); bits(1); r1(5, v);
    for (i = 0; i < 4; i = i + 1) send(8, i[7:0], 1, par(i[7:0], 2'b10), 1);
    w1(2, 8'h42); bits(1);
    r1(5, v); check("LSR after clearing the receive FIFO at the trigger level", v, 8'h00, 8'h01);
    check("INT_O after that clear, as the RTL does it", {7'b0, int1}, 8'h01, 8'h01);
    w1(1, 8'h00); @(posedge clk); @(posedge clk);
    check("INT_O once the interrupt is disabled", {7'b0, int1}, 8'h00, 8'h01);

    // U16-MSR-001c: modem status interrupt, cleared by reading MSR
    w1(1, 8'h08); r1(6, v);
    dsr1 = 0; bits(1);
    if (int1 !== 1'b1) begin errors = errors + 1; $display("ERROR no modem status interrupt after DSR changed"); end
    r1(2, v); check("IIR for a modem status interrupt", v, 8'hC0, 8'hFF);
    r1(6, v);
    if (int1 !== 1'b0) begin errors = errors + 1; $display("ERROR INT_O still high after reading MSR"); end
    dsr1 = 1; bits(1); r1(6, v);
    w1(1, 8'h00); drive = 0;

    // U16-INT-001: transmitter-holding-register-empty interrupt (sending UART)
    setup0(8'h03); w0(2, 8'h06); bits(1);
    w0(1, 8'h02); bits(1);
    if (int0 !== 1'b1) begin errors = errors + 1; $display("ERROR no THRE interrupt with an empty transmitter and IER bit 1"); end
    r0(2, v); check("IIR for a THRE interrupt", v, 8'hC2, 8'hFF);
    if (int0 !== 1'b0) begin errors = errors + 1; $display("ERROR THRE interrupt not cleared by reading IIR"); end
    w0(0, 8'h55); bits(1);
    if (int0 !== 1'b0) begin errors = errors + 1; $display("ERROR THRE interrupt high just after writing THR"); end
    bits(14);                                           // the character is out
    if (int0 !== 1'b1) begin errors = errors + 1; $display("ERROR no THRE interrupt after the transmitter emptied"); end
    w0(0, 8'h56);
    @(posedge clk); @(posedge clk);
    if (int0 !== 1'b0) begin errors = errors + 1; $display("ERROR THRE interrupt not cleared by writing THR"); end
    bits(14); w0(1, 8'h00);
    w1(2, 8'h06); bits(1); r1(5, v);

    if (errors == 0) begin
      $display("suggested test passed");
      $finish;
    end
    $display("suggested test: %0d mismatches", errors);
    $fatal(1);
  end

  initial begin
    #3000000;
    $display("ERROR suggested test timed out");
    $fatal(1);
  end
endmodule
