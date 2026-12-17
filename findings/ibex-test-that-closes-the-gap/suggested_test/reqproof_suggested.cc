// Simulation driver for reqproof_suggested_top (reqproof suggested test for Ibex).
// The same as dv/riscv_compliance/ibex_riscv_compliance.cc, for the other top-level.
#include "verilated_toplevel.h"
#include "verilator_memutil.h"
#include "verilator_sim_ctrl.h"

int main(int argc, char **argv) {
  reqproof_suggested_top top;
  VerilatorMemUtil memutil;
  VerilatorSimCtrl &simctrl = VerilatorSimCtrl::GetInstance();
  simctrl.SetTop(&top, &top.IO_CLK, &top.IO_RST_N,
                 VerilatorSimCtrlFlags::ResetPolarityNegative);

  MemArea ram("TOP.reqproof_suggested_top.u_ram.u_ram", 64 * 1024 / 4, 4);

  memutil.RegisterMemoryArea("ram", 0x0, &ram);
  simctrl.RegisterExtension(&memutil);

  return simctrl.Exec(argc, argv).first;
}
