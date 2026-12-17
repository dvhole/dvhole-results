// Suggested test for lowRISC Ibex, written for reqproof (not part of Ibex).
//
// The compliance top-level (dv/riscv_compliance/rtl/ibex_riscv_compliance.sv) ties every
// interrupt input and the debug request to 0, so the shipped tests can never reach them.
// This top-level is that one with a small control device instead of the test utility, so
// that a program can raise interrupts, a debug request and bus errors, and report its
// verdict. The core and its parameters are exactly those of the compliance top-level
// (the same defaults), except that debug mode gets its own addresses
// (DmHaltAddr 0x1000, DmExceptionAddr 0x1100), and mhartid reads 5.
//
// Control device at 0x30000 (1 kB):
//   0x30000  write: end of test. 1 prints "SUGGESTED IBEX PASS", anything else
//            "SUGGESTED IBEX FAIL check <value>"; then the simulation stops.
//   0x30004  write: interrupt and debug lines, held until written again:
//            bit 0 irq_software, 1 irq_timer, 2 irq_external, 3 irq_nm, 4 debug_req.
//   0x30008  write: raise the lines in bit mask <value[4:0]> after <value[31:8]> clocks.
//   0x3000C  write: print "SUGGESTED IBEX CHECK <value>" (progress).
// Any address outside RAM (0x0 to 0xFFFF) and this device gets a bus error from the bus.
module reqproof_suggested_top (
  input IO_CLK,
  input IO_RST_N
);

  parameter ibex_pkg::base_isa_e BaseIsa  = ibex_pkg::BaseIsaRV32IorCHERIoT;
  parameter bit          PMPEnable        = 1'b0;
  parameter int unsigned PMPGranularity   = 0;
  parameter int unsigned PMPNumRegions    = 4;
  parameter int unsigned MHPMCounterNum   = 0;
  parameter int unsigned MHPMCounterWidth = 40;
  parameter bit RV32E                     = 1'b0;
  parameter ibex_pkg::rv32m_e RV32M       = ibex_pkg::RV32MFast;
  parameter ibex_pkg::rv32b_e RV32B       = ibex_pkg::RV32BNone;
  parameter ibex_pkg::rv32zc_e RV32ZC     = ibex_pkg::RV32Zca;
  parameter ibex_pkg::regfile_e RegFile   = ibex_pkg::RegFileFF;
  parameter bit BranchTargetALU           = 1'b0;
  parameter bit WritebackStage            = 1'b0;
  parameter bit ICache                    = 1'b0;
  parameter bit ICacheECC                 = 1'b0;
  parameter bit ICacheTweakInfection      = 1'b0;
  parameter bit BranchPredictor           = 1'b0;
  parameter bit SecureIbex                = 1'b0;
  parameter int unsigned LockstepOffset   = 1;
  parameter bit ICacheScramble            = 1'b0;
  parameter bit DbgTriggerEn              = 1'b0;
  parameter int unsigned DbgHwBreakNum    = 1;

  logic clk_sys, rst_sys_n;
  assign clk_sys = IO_CLK;
  assign rst_sys_n = IO_RST_N;

  typedef enum logic[0:0] { CoreD, CoreI } bus_host_e;
  typedef enum logic { Ram, Ctl } bus_device_e;
  localparam int unsigned NrDevices = 2;
  localparam int unsigned NrHosts = 2;
  localparam int unsigned RamSizeWords = 64*1024/4;

  logic           host_req    [NrHosts];
  logic           host_gnt    [NrHosts];
  logic [31:0]    host_addr   [NrHosts];
  logic           host_we     [NrHosts];
  logic [ 3:0]    host_be     [NrHosts];
  logic [31:0]    host_wdata  [NrHosts];
  logic           host_rvalid [NrHosts];
  logic [31:0]    host_rdata  [NrHosts];
  logic           host_err    [NrHosts];

  logic           device_req    [NrDevices];
  logic [31:0]    device_addr   [NrDevices];
  logic           device_we     [NrDevices];
  logic [ 3:0]    device_be     [NrDevices];
  logic [31:0]    device_wdata  [NrDevices];
  logic           device_rvalid [NrDevices];
  logic [31:0]    device_rdata  [NrDevices];
  logic           device_err    [NrDevices];

  logic [31:0] cfg_device_addr_base [NrDevices];
  logic [31:0] cfg_device_addr_mask [NrDevices];
  assign cfg_device_addr_base[Ram] = 32'h0;
  assign cfg_device_addr_mask[Ram] = ~32'(RamSizeWords * 4 - 1);
  assign cfg_device_addr_base[Ctl] = 32'h30000;
  assign cfg_device_addr_mask[Ctl] = ~32'h3FF;

  // The core has no instruction-side writes.
  assign host_we[CoreI]    = 1'b0;
  assign host_be[CoreI]    = 4'hF;
  assign host_wdata[CoreI] = '0;

  bus #(
    .NrDevices   (NrDevices),
    .NrHosts     (NrHosts  ),
    .DataWidth   (32       ),
    .AddressWidth(32       )
  ) u_bus (
    .clk_i               (clk_sys),
    .rst_ni              (rst_sys_n),
    .host_req_i          (host_req     ),
    .host_gnt_o          (host_gnt     ),
    .host_addr_i         (host_addr    ),
    .host_we_i           (host_we      ),
    .host_be_i           (host_be      ),
    .host_wdata_i        (host_wdata   ),
    .host_rvalid_o       (host_rvalid  ),
    .host_rdata_o        (host_rdata   ),
    .host_err_o          (host_err     ),
    .device_req_o        (device_req   ),
    .device_addr_o       (device_addr  ),
    .device_we_o         (device_we    ),
    .device_be_o         (device_be    ),
    .device_wdata_o      (device_wdata ),
    .device_rvalid_i     (device_rvalid),
    .device_rdata_i      (device_rdata ),
    .device_err_i        (device_err   ),
    .cfg_device_addr_base,
    .cfg_device_addr_mask
  );

  // Interrupt and debug lines driven by the control device.
  logic [4:0] lines_q;
  logic [4:0] delayed_mask_q;
  logic [23:0] delay_q;

  ibex_top_tracing #(
      .BaseIsa                   (BaseIsa             ),
      .PMPEnable                 (PMPEnable           ),
      .PMPGranularity            (PMPGranularity      ),
      .PMPNumRegions             (PMPNumRegions       ),
      .MHPMCounterNum            (MHPMCounterNum      ),
      .MHPMCounterWidth          (MHPMCounterWidth    ),
      .RV32E                     (RV32E               ),
      .RV32M                     (RV32M               ),
      .RV32B                     (RV32B               ),
      .RV32ZC                    (RV32ZC              ),
      .RegFile                   (RegFile             ),
      .BranchTargetALU           (BranchTargetALU     ),
      .WritebackStage            (WritebackStage      ),
      .ICache                    (ICache              ),
      .ICacheECC                 (ICacheECC           ),
      .ICacheTweakInfection      (ICacheTweakInfection),
      .BranchPredictor           (BranchPredictor     ),
      .DbgTriggerEn              (DbgTriggerEn        ),
      .DbgHwBreakNum             (DbgHwBreakNum       ),
      .SecureIbex                (SecureIbex          ),
      .LockstepOffset            (LockstepOffset      ),
      .ICacheScramble            (ICacheScramble      ),
      .DmBaseAddr                (32'h00001000        ),
      .DmAddrMask                (32'h00000FFF        ),
      .DmHaltAddr                (32'h00001000        ),
      .DmExceptionAddr           (32'h00001100        ),
      .CheriotRevBitmapAddrWidth (32'd11              ),
      .CheriotRevBitmapBaseAddr  (32'h0               )
    ) u_top (
      .clk_i                     (clk_sys              ),
      .rst_ni                    (rst_sys_n            ),
      .test_en_i                 ('b0                  ),
      .scan_rst_ni               (1'b1                 ),
      .ram_cfg_icache_tag_i      ('{default: prim_ram_1p_pkg::RAM_1P_CFG_REQ_DEFAULT}),
      .ram_cfg_icache_tag_o      (                     ),
      .ram_cfg_icache_data_i     ('{default: prim_ram_1p_pkg::RAM_1P_CFG_REQ_DEFAULT}),
      .ram_cfg_icache_data_o     (                     ),
      .hart_id_i                 (32'h5                ),
      // First instruction executed is at 0x0 + 0x80
      .boot_addr_i               (32'h00000000         ),
      .trvk_heap_base_addr_i     (32'h00000000         ),
      .cheriot_enable_i          (ibex_pkg::IbexMuBiOff),
      .instr_req_o               (host_req[CoreI]      ),
      .instr_gnt_i               (host_gnt[CoreI]      ),
      .instr_rvalid_i            (host_rvalid[CoreI]   ),
      .instr_addr_o              (host_addr[CoreI]     ),
      .instr_rdata_i             (host_rdata[CoreI]    ),
      .instr_rdata_intg_i        ('0                   ),
      .instr_err_i               (host_err[CoreI]      ),
      .data_req_o                (host_req[CoreD]      ),
      .data_gnt_i                (host_gnt[CoreD]      ),
      .data_rvalid_i             (host_rvalid[CoreD]   ),
      .data_we_o                 (host_we[CoreD]       ),
      .data_be_o                 (host_be[CoreD]       ),
      .data_addr_o               (host_addr[CoreD]     ),
      .data_wdata_o              (host_wdata[CoreD]    ),
      .data_wdata_intg_o         (                     ),
      .data_tag_o                (                     ),
      .data_rdata_i              (host_rdata[CoreD]    ),
      .data_rdata_intg_i         ('0                   ),
      .data_tag_i                (1'b0                 ),
      .data_err_i                (host_err[CoreD]      ),
      .trvk_revbm_req_o          (                     ),
      .trvk_revbm_gnt_i          (1'b0                 ),
      .trvk_revbm_rvalid_i       (1'b0                 ),
      .trvk_revbm_addr_o         (                     ),
      .trvk_revbm_rdata_i        ('0                   ),
      .trvk_revbm_rdata_intg_i   ('0                   ),
      .trvk_revbm_err_i          (1'b0                 ),
      .irq_software_i            (lines_q[0]           ),
      .irq_timer_i               (lines_q[1]           ),
      .irq_external_i            (lines_q[2]           ),
      .irq_fast_i                (15'b0                ),
      .irq_nm_i                  (lines_q[3]           ),
      .scramble_key_valid_i      ('0                   ),
      .scramble_key_i            ('0                   ),
      .scramble_nonce_i          ('0                   ),
      .scramble_req_o            (                     ),
      .debug_req_i               (lines_q[4]           ),
      .crash_dump_o              (                     ),
      .double_fault_seen_o       (                     ),
      .fetch_enable_i            (ibex_pkg::IbexMuBiOn ),
      .mcounteren_writable_i     (ibex_pkg::IbexMuBiOn ),
      .alert_minor_o             (                     ),
      .alert_major_internal_o    (                     ),
      .alert_major_bus_o         (                     ),
      .core_sleep_o              (                     ),
      .lockstep_cmp_en_o         (                     ),
      .data_req_shadow_o         (                     ),
      .data_we_shadow_o          (                     ),
      .data_be_shadow_o          (                     ),
      .data_addr_shadow_o        (                     ),
      .data_wdata_shadow_o       (                     ),
      .data_wdata_intg_shadow_o  (                     ),
      .instr_req_shadow_o        (                     ),
      .instr_addr_shadow_o       (                     )
    );

  ram_1p #(
      .Depth(RamSizeWords)
    ) u_ram (
      .clk_i    (clk_sys           ),
      .rst_ni   (rst_sys_n         ),
      .req_i    (device_req[Ram]   ),
      .we_i     (device_we[Ram]    ),
      .be_i     (device_be[Ram]    ),
      .addr_i   (device_addr[Ram]  ),
      .wdata_i  (device_wdata[Ram] ),
      .rvalid_o (device_rvalid[Ram]),
      .rdata_o  (device_rdata[Ram] )
    );

  // Control device: answers every access in the next cycle, reads return 0.
  logic ctl_rvalid_q;
  assign device_rvalid[Ctl] = ctl_rvalid_q;
  assign device_rdata[Ctl]  = '0;
  assign device_err[Ctl]    = 1'b0;
  assign device_err[Ram]    = 1'b0;

  always_ff @(posedge clk_sys or negedge rst_sys_n) begin
    if (!rst_sys_n) begin
      ctl_rvalid_q   <= 1'b0;
      lines_q        <= '0;
      delayed_mask_q <= '0;
      delay_q        <= '0;
    end else begin
      ctl_rvalid_q <= device_req[Ctl];
      if (delay_q != 0) begin
        delay_q <= delay_q - 1;
        if (delay_q == 1) lines_q <= lines_q | delayed_mask_q;
      end
      if (device_req[Ctl] && device_we[Ctl]) begin
        unique case (device_addr[Ctl][9:0])
          10'h000: begin
            if (device_wdata[Ctl] == 32'd1) $display("SUGGESTED IBEX PASS");
            else $display("SUGGESTED IBEX FAIL check %0d", device_wdata[Ctl]);
            $finish;
          end
          10'h004: lines_q <= device_wdata[Ctl][4:0];
          10'h008: begin
            delayed_mask_q <= device_wdata[Ctl][4:0];
            delay_q        <= device_wdata[Ctl][31:8];
          end
          10'h00C: $display("SUGGESTED IBEX CHECK %0d", device_wdata[Ctl]);
          default: ;
        endcase
      end
    end
  end

endmodule
