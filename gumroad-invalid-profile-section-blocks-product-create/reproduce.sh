#!/usr/bin/env bash
# The rig and the probe are the control case's (same two commits, same probe file, scenario C is this
# finding). This runs the control's reproduce.sh and keeps only the product-creation lines. RECORD=1
# and AGENT=0 pass through unchanged.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CONTROL="$HERE/../controls/gumroad-closure-blocked-by-invalid-owned-record"
export REPO="${REPO:-$HERE/repo}"

"$CONTROL/reproduce.sh" 2>&1 | grep -E "^== |POST /api/v2/products|created row|API create|new product page|examples,|HTTP POST /api/v2/products|SellerProfileProductsSection|default_product_sort|Link#save|-> 200|Traces:|Expected, C"

echo "Expected on both sides: POST /api/v2/products success=false with the default_product_sort schema message and no row,"
echo "then success=true once the section is repaired. The PR changed closure only. The review written from it is $HERE/REVIEW.md."
