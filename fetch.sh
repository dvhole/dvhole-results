#!/usr/bin/env bash
# Clones each audited project at the exact commit the results were measured on, into third_party/.
# Usage: ./fetch.sh [name ...]   (no name: all)
set -euo pipefail
cd "$(dirname "$0")"
PINS="
freecores_i2c       https://github.com/freecores/i2c     3b067f00ccced753b0502024766a51f58f3e04bc
secworks_aes_before https://github.com/secworks/aes      80dc4718e1dcbbdb4b0dd1bdb393d8f7b98981dc
secworks_aes_fixed  https://github.com/secworks/aes      c1adfd2eaf331345cca3d66c021aad8d99f2b743
ibex_before         https://github.com/lowRISC/ibex           741f02acd1a9dddf5d4ce04a7274b97a04b60264
ibex_fixed          https://github.com/lowRISC/ibex           4abb56993de5b972c98a1158fca4e644eabb15e1
ibex_audit          https://github.com/lowRISC/ibex           3d524f19ee8e464b3fb0e29c77dc9ff45934815a
riscv_compliance    https://github.com/riscv/riscv-compliance 844c6660ef3f0d9b96957991109dfd80cc4938e2
secworks_sha256     https://github.com/secworks/sha256   837c5cc396f001d18f2c765721c585716eb439ae
olofk_uart16550     https://github.com/olofk/uart16550   dbc4d72fd5d12423cce84a3520900b3d79bfcd9b
zipcpu_wbuart32     https://github.com/ZipCPU/wbuart32   f43a6b83c3a70fb2ac0696a45c5545b233fb860b
"
names=("$@"); [ ${#names[@]} -eq 0 ] && names=($(echo "$PINS" | awk 'NF {print $1}'))
mkdir -p third_party
for n in "${names[@]}"; do
  read -r url commit <<< "$(echo "$PINS" | awk -v n="$n" '$1 == n {print $2, $3}')"
  [ -n "${url:-}" ] || { echo "unknown project: $n" >&2; exit 2; }
  [ -d "third_party/$n/.git" ] || git clone --quiet "$url" "third_party/$n"
  git -C "third_party/$n" fetch --quiet origin "$commit" 2>/dev/null || true
  git -C "third_party/$n" checkout --quiet "$commit"
  [ "$(git -C "third_party/$n" rev-parse HEAD)" = "$commit" ] || { echo "$n is not at $commit" >&2; exit 1; }
  echo "$n at $commit"
done
