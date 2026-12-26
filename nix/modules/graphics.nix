# Graphics, by vendor. The installer writes the vendors it found on the target
# machine; nothing here is enabled for hardware that is not in the list.
{ config, lib, pkgs, ... }:

let
  cfg = config.nixosInstaller.graphics;
  has = vendor: lib.elem vendor cfg.vendors;
  igpu = if has "intel" then "intelBusId" else "amdgpuBusId";
in
{
  options.nixosInstaller.graphics = {
    vendors = lib.mkOption {
      type = lib.types.listOf (lib.types.enum [ "intel" "amd" "nvidia" "virtual" ]);
      default = [ ];
      example = [ "intel" "nvidia" ];
      description = "GPU vendors in this machine.";
    };

    virtualisation = lib.mkOption {
      type = lib.types.enum [ "none" "qemu" "virtualbox" "vmware" "hyperv" ];
      default = "none";
      description = "Hypervisor this system runs under, for its guest tools.";
    };

    nvidia = {
      branch = lib.mkOption {
        type = lib.types.enum [ "stable" "production" "latest" "beta" "legacy_580" ];
        default = "stable";
        description = ''
          Driver branch from nixpkgs. Maxwell, Pascal and Volta cards (GTX 750 to
          GTX 10xx) need `legacy_580`: later branches dropped them.
        '';
      };
      open = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Use NVIDIA's open kernel module. Needs Turing (RTX 20 / GTX 16) or newer.";
      };
      prime = {
        enable = lib.mkEnableOption "PRIME render offload, for laptops with an integrated and an NVIDIA GPU";
        nvidiaBusId = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "PCI:1:0:0";
          description = "Bus ID of the NVIDIA GPU.";
        };
        integratedBusId = lib.mkOption {
          type = lib.types.str;
          default = "";
          example = "PCI:0:2:0";
          description = "Bus ID of the integrated GPU.";
        };
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.vendors != [ ]) {
      hardware.graphics.enable = lib.mkDefault true;
    })

    (lib.mkIf (has "intel") {
      # VA-API for Broadwell and newer; older chips fall back to i965.
      hardware.graphics.extraPackages = with pkgs; [ intel-media-driver intel-vaapi-driver ];
    })

    (lib.mkIf (has "amd") {
      hardware.amdgpu.initrd.enable = lib.mkDefault true;
    })

    (lib.mkIf (has "nvidia") {
      assertions = [
        {
          assertion = cfg.nvidia.prime.enable -> (has "intel" || has "amd");
          message = "nixosInstaller.graphics.nvidia.prime needs \"intel\" or \"amd\" in nixosInstaller.graphics.vendors.";
        }
        {
          assertion = cfg.nvidia.open -> cfg.nvidia.branch != "legacy_580";
          message = "nixosInstaller.graphics.nvidia: cards that need legacy_580 cannot use the open kernel module; set open = false.";
        }
      ];

      services.xserver.videoDrivers = [ "nvidia" ]; # read by the NVIDIA module on Wayland too
      hardware.nvidia = {
        modesetting.enable = true;
        inherit (cfg.nvidia) open;
        package = lib.mkDefault config.boot.kernelPackages.nvidiaPackages.${cfg.nvidia.branch};
        # Saves video memory across suspend; without it the session comes back corrupted.
        powerManagement.enable = lib.mkDefault true;
      };

      # niri's documented workaround for the driver keeping freed buffers around
      # (about 1 GiB of VRAM for the compositor instead of about 100 MiB).
      environment.etc."nvidia/nvidia-application-profiles-rc.d/50-niri-vram.json".text = builtins.toJSON {
        rules = [{
          pattern = { feature = "procname"; matches = "niri"; };
          profile = "Limit Free Buffer Pool On Wayland Compositors";
        }];
        profiles = [{
          name = "Limit Free Buffer Pool On Wayland Compositors";
          settings = [{ key = "GLVidHeapReuseRatio"; value = 0; }];
        }];
      };
    })

    (lib.mkIf (has "nvidia" && cfg.nvidia.prime.enable) {
      hardware.nvidia = {
        prime = {
          offload.enable = true;
          offload.enableOffloadCmd = true; # `nvidia-offload <program>`
          nvidiaBusId = cfg.nvidia.prime.nvidiaBusId;
          ${igpu} = cfg.nvidia.prime.integratedBusId;
        };
        # Lets the dGPU power down when idle; the hardware needs Turing or newer.
        powerManagement.finegrained = lib.mkDefault cfg.nvidia.open;
      };
    })

    (lib.mkIf (cfg.virtualisation != "none") {
      # Ghostty needs OpenGL 4.3 and closes at once on a virtual GPU, which
      # stops at 4.2 or lower.
      nixpkgs.overlays = [
        (final: prev: { ghostty = final.callPackage ../software-gl.nix { } prev.ghostty; })
      ];
    })
    (lib.mkIf (cfg.virtualisation == "qemu") {
      services.qemuGuest.enable = true;
      services.spice-vdagentd.enable = true;
    })
    (lib.mkIf (cfg.virtualisation == "virtualbox") { virtualisation.virtualbox.guest.enable = true; })
    (lib.mkIf (cfg.virtualisation == "vmware") { virtualisation.vmware.guest.enable = true; })
    (lib.mkIf (cfg.virtualisation == "hyperv") { virtualisation.hypervGuest.enable = true; })
  ];
}
