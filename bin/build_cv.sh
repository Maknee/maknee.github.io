#!/usr/bin/env bash
# Rebuild the PDF served at /cv/ from the CV source in tmp/.
# Usage: bin/build_cv.sh   (run from the repo root)
set -euo pipefail
src=tmp/Henry-Zhu-LLM-Performance-CV.tex
out=tmp/cv-build
mkdir -p "$out"
for pass in 1 2; do
  pdflatex -interaction=nonstopmode -halt-on-error -jobname=cv -output-directory="$out" "$src" > "$out/build.log"
done
cp "$out/cv.pdf" cv/Henry_Zhu_CV.pdf
echo "wrote cv/Henry_Zhu_CV.pdf"
