# What:   Custom installer image (NVIDIA r39.2.1 nvgpu kernel modules for the Jetson Orin NX); install disk /dev/nvme0n1
# Why:    JetPack 7 (Jetson Linux r39.2, CUDA 13). The Jetson GPU needs the matching kernel and out-of-tree modules. The image is
#         upstream's build, ghcr.io/schwankner/custom-installer-jp7 (schwankner/talos-jetson-orin; our fork no longer builds
#         nv1's image, plan .plans/nv1-upstream-installer). It is public, nv1 pulls it anonymously.
#         The tag is the plain Talos version (v<talos>, TALOS_VERSION), an alias that upstream pushes next to the compound tag
#         <talos>-<kernel>-nvgpu39.2.1-jp7[-N] of the same image, so tuppr can swap the tag. Upstream moves the alias when it
#         re-releases a Talos version: before a bump, check that it is the release upstream's README names
#         (docs/src/k8s/tuppr.md, "nv1 and the alias tag"). The kernel module ABI must match the image (provision/talos/README.md).
#         The disk selector comes from all/30-install.yaml (Talos 1.14.5 or newer keeps it when this patch merges in).
# Nodes:  nv1
# Apply:  install-only
apiVersion: v1alpha1
kind: UnattendedInstallConfig
installer:
  image: ghcr.io/schwankner/custom-installer-jp7:${TALOS_VERSION}
