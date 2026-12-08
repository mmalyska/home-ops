#!/bin/sh
# Downloads the r39 userspace libraries libcuda needs from NVIDIA's apt repository
# (component "som") into /var/lib/nvidia-tegra-libs/tegra if missing or of another version.
# The package versions and SHA-256 sums are pinned (taken from
# https://repo.download.nvidia.com/jetson/som/dists/r39.2/main/binary-arm64/Packages);
# Upstream's CI (schwankner/talos-jetson-orin, .github/workflows/check-r39-userspace.yaml) ran this
# script and checked that the result is the complete closure of libcuda.so.1. DEST and APT_BASE can
# be overridden.
set -eu
DEST="${DEST:-/nvidia-libs/tegra}"
APT_BASE="${APT_BASE:-https://repo.download.nvidia.com/jetson/som}"
REL="39.2.1-20260806224157"
PKGS="nvidia-l4t-core:277a6fb25f2c06cc2dee6d352bef3abb15929739f396fea1cee70d1dea83008b
nvidia-l4t-cuda-nvgpu:a70b1a731eaaf8a528428f1f8fe882ba5b06d670d8ffe28c338342fd195eb302
nvidia-l4t-cuda:a8f65b17c3dc9cae34d77e3a3481b809a49443d83241d85d5fea36525af6ab51"
# PTX JIT compiler: libcuda loads it for any kernel without native sm_87 code (stock Ollama,
# PyTorch and vLLM wheels). It is not in the L4T debs; the "common" component's CUDA
# compat package carries it. Only this one file is used, never that package's libcuda.
# 595.71.05 is the newest 595.x there; the node driver is 595.78.
PTX_BASE="${PTX_BASE:-https://repo.download.nvidia.com/jetson/common}"
PTX_VER="595.71.05"
PTX_DEB="cuda-compat-13-2_${PTX_VER}-1ubuntu1_arm64.deb"
PTX_SHA="c0ff7784c64be2896997d1a5a64f774d6f2d13f3a152e496eeb8400a6ce2cd88"
MARK="${DEST}/.l4t-${REL}-ptx${PTX_VER}"
MIN_SIZE=50000000   # libcuda.so.1.1 is about 91 MB

if [ -f "${MARK}" ] && \
   [ "$(stat -c%s "${DEST}/libcuda.so.1.1" 2>/dev/null || echo 0)" -gt "${MIN_SIZE}" ]; then
  echo "JetPack r39 libs ${REL} already present ($(ls "${DEST}" | wc -l) files). Skipping."
  exit 0
fi

echo "JetPack r39 libs ${REL} missing or stale, installing from ${APT_BASE}..."
if ! command -v curl >/dev/null 2>&1; then
  apt-get update -qq && apt-get install -y -qq curl ca-certificates
fi

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
for e in ${PKGS}; do
  p="${e%%:*}"; sha="${e##*:}"
  f="${p}_${REL}_arm64.deb"
  curl -fsSL --retry 3 -o "${TMP}/${f}" "${APT_BASE}/pool/main/n/${p}/${f}"
  echo "${sha}  ${TMP}/${f}" | sha256sum -c -
  dpkg-deb -x "${TMP}/${f}" "${TMP}/x-${p}"
done

curl -fsSL --retry 3 -o "${TMP}/${PTX_DEB}" \
  "${PTX_BASE}/pool/main/n/nvidia-graphics-drivers/${PTX_DEB}"
echo "${PTX_SHA}  ${TMP}/${PTX_DEB}" | sha256sum -c -
# Extract just the one library (the package unpacks to about 400 MB).
PTX_LIB="usr/local/cuda-13.2/compat/libnvidia-ptxjitcompiler.so.${PTX_VER}"
mkdir -p "${TMP}/x-ptx"
dpkg-deb --fsys-tarfile "${TMP}/${PTX_DEB}" | tar -xf - -C "${TMP}/x-ptx" "./${PTX_LIB}"

NEW="${DEST}.new"
rm -rf "${NEW}" && mkdir -p "${NEW}"
NV=usr/lib/aarch64-linux-gnu/nvidia
for l in libnvos libnvrm_chip libnvrm_gpu libnvrm_host1x libnvrm_mem libnvrm_sync \
         libnvsciipc libnvsocsys libnvtegrahv; do
  cp -L "${TMP}/x-nvidia-l4t-core/${NV}/${l}.so" "${NEW}/"
done
cp -L "${TMP}/x-nvidia-l4t-cuda-nvgpu/opt/nvidia/l4t-gpu-libs/nvgpu/libcuda.so.1.1" "${NEW}/"
# libcuda dlopen()s these two at cuInit; without libnvcucompat.so cuInit returns 999
for l in libnvcucompat libnvcuextend; do
  cp -L "${TMP}/x-nvidia-l4t-cuda/${NV}/${l}.so" "${NEW}/"
done
cp -L "${TMP}/x-ptx/${PTX_LIB}" "${NEW}/"
ln -s "libnvidia-ptxjitcompiler.so.${PTX_VER}" "${NEW}/libnvidia-ptxjitcompiler.so.1"
ln -s libcuda.so.1.1 "${NEW}/libcuda.so.1"
ln -s libcuda.so.1 "${NEW}/libcuda.so"
touch "${NEW}/${MARK##*/}"
rm -rf "${DEST}" && mv "${NEW}" "${DEST}"

echo "Done. $(ls "${DEST}" | wc -l) files installed."
echo "  libcuda.so.1.1 : $(stat -c%s "${DEST}/libcuda.so.1.1") bytes"
echo "  ptxjit         : $(stat -c%s "${DEST}/libnvidia-ptxjitcompiler.so.${PTX_VER}") bytes"
