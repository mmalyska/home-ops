#!/bin/sh
# Runs in the long-lived container: sets up firmware, device
# permissions, and writes the CDI spec.  Loops every 60 s to regenerate the
# spec if /var/run is cleared (tmpfs reset after host reboot).
set -e

CDI_DIR=/var/run/cdi
CDI_SPEC="${CDI_DIR}/nvidia-jetson.yaml"
FW_NEW=/host-firmware/nvidia/ga10b
FW_SRC=/host-firmware/ga10b
FW_DEST=/host-var/fw-fresh/ga10b

write_cdi_spec() {
  mkdir -p "${CDI_DIR}"

  # Open the spec file and write each section with echo/printf.
  # We avoid heredocs because the YAML-in-YAML nesting makes indentation
  # tricky; individual echo statements are unambiguous.

  {
    echo 'cdiVersion: "0.5.0"'
    echo 'kind: "nvidia.com/gpu"'
    echo 'devices:'
    echo '  - name: "0"'
    echo '    containerEdits:'
    echo '      deviceNodes:'
    # Device strategy: inject all nvgpu/* devices + /dev/dri/renderD128.
    #
    # /dev/dri/renderD128 is the DRM render node created by tegra-drm.ko (OE4T build).
    # libcuda.so opens this node during cuInit to enumerate the iGPU.
    # Without it, cuInit returns 801 (CUDA_ERROR_NOT_SUPPORTED).
    #
    # r39: the libraries also open /dev/host1x-fence and whichever /dev/nvhost-* and
    # /dev/host1x-* nodes exist; those are injected below when they are real char devices.

    # All /dev/nvgpu/igpu0/* char devices
    for dev in $(find /dev/nvgpu/igpu0/ -type c 2>/dev/null | sort); do
      printf '        - path: %s\n          permissions: rw\n' "${dev}"
    done

    # /dev/nvmap — required for GPU memory allocation
    if [ -c /dev/nvmap ]; then
      printf '        - path: /dev/nvmap\n          permissions: rw\n'
    fi

    # /dev/host1x-fence (host1x-fence.ko) and any /dev/nvhost-* / /dev/host1x-* node that
    # exists. Only real char devices: CDI rejects symlinks ("not a device node").
    for dev in $(find /dev -maxdepth 1 \( -name 'host1x-*' -o -name 'nvhost-*' \) -type c 2>/dev/null | sort); do
      printf '        - path: %s\n          permissions: rw\n' "${dev}"
    done

    # /dev/dri/renderD128: DRM render node created by tegra-drm.ko (OE4T build).
    # Required by libcuda.so for GPU enumeration on Tegra (cuInit).
    # Inject only when the node actually exists (requires tegra-drm extension).
    if [ -c /dev/dri/renderD128 ]; then
      printf '        - path: /dev/dri/renderD128\n          permissions: rw\n'
    fi
    echo '      mounts:'
    echo '        # Bind-mount the JetPack r39 library directory written by the restore-libs'
    echo '        # init container (libcuda and the libraries it needs).'
    echo '        - hostPath: /var/lib/nvidia-tegra-libs/tegra'
    echo '          containerPath: /usr/lib/aarch64-linux-gnu/nvidia'
    echo '          options: [ro, bind]'
    echo '      env:'
    echo '        # Prepend the r39 libs so they shadow any stubs in the image.'
    echo '        - "LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu/nvidia:/usr/local/cuda/lib:/usr/local/cuda/lib64:/usr/local/cuda/compat"'
    # containerEdits at spec root must be an object (ContainerEdits), not an
    # array.  Omit it entirely — it is optional and defaults to empty.
    # (Writing 'containerEdits: []' causes containerd to reject the spec with
    #  "cannot unmarshal array into Go struct field Spec.containerEdits")
  } > "${CDI_SPEC}"

  DEV_COUNT=$(grep -c 'path: /dev/' "${CDI_SPEC}" 2>/dev/null || echo 0)
  echo "[cdi-setup] CDI spec written: ${CDI_SPEC} (${DEV_COUNT} device nodes)"
}

# ── Firmware (two layouts) ─────────────────────────────────────────────
if [ -d "${FW_NEW}" ]; then
  # New layout: the kernel loads the firmware from its default search path.
  # Remove the copy that the old-layout branch made. Without the copy the kernel
  # falls back to its default search path, even while the old firmware_class.path
  # setting is still active (until the next reboot).
  echo "[cdi-setup] firmware: new layout (${FW_NEW}), no copy, no firmware_class.path"
  if [ -d /host-var/fw-fresh ]; then
    rm -rf /host-var/fw-fresh
    echo "[cdi-setup] removed the old firmware copy in /var/fw-fresh"
  fi
else
  # Old layout: copy to NVMe and redirect firmware_class.path there.
  # /var survives node upgrades, and firmware_class.path points at it,
  # so a copy made once would shadow newer firmware from the node image
  # (JetPack 6 PMU firmware on a JetPack 7 nvgpu: the PMU does not boot and the
  # node resets). Copy every file that is missing or differs, drop the extras.
  echo "[cdi-setup] firmware: old layout (${FW_SRC}), copy to /var/fw-fresh"
  if [ -d "${FW_SRC}" ]; then
    mkdir -p "${FW_DEST}"
    for f in "${FW_SRC}"/*; do
      b=$(basename "${f}")
      if ! cmp -s "${f}" "${FW_DEST}/${b}"; then
        echo "[cdi-setup] firmware: updating ${b}"
        cp -f "${f}" "${FW_DEST}/${b}"
      fi
    done
    for f in "${FW_DEST}"/*; do
      [ -e "${f}" ] || continue
      [ -e "${FW_SRC}/$(basename "${f}")" ] || { echo "[cdi-setup] firmware: removing stale $(basename "${f}")"; rm -f "${f}"; }
    done
  else
    echo "[cdi-setup] WARNING: ${FW_SRC} not found, firmware not synced"
  fi
  echo "[cdi-setup] Redirecting firmware_class.path -> /var/fw-fresh"
  echo -n '/var/fw-fresh' > /sys/module/firmware_class/parameters/path
fi

# ── Device permissions ────────────────────────────────────────────────
for dev in \
    $(find /dev/nvgpu/ -type c 2>/dev/null) \
    $(find /dev/ -maxdepth 1 \( -name 'nvhost-*' -o -name 'host1x-*' \) -type c 2>/dev/null) \
    /dev/nvmap; do
  if [ -e "${dev}" ]; then chmod 666 "${dev}" 2>/dev/null || true; fi
done

# ── Initial CDI spec write ─────────────────────────────────────────────
write_cdi_spec
echo "[cdi-setup] Setup complete — entering watch loop (60 s interval)"

# ── Watch loop: regenerate spec if /var/run is cleared ─────────────────
while true; do
  sleep 60
  if [ ! -f "${CDI_SPEC}" ]; then
    echo "[cdi-setup] CDI spec missing — regenerating..."
    write_cdi_spec
  fi
done
