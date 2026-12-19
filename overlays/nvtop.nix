final: prev: {
  nvtopPackages = prev.nvtopPackages // {
    nvidia-intel = final.nvtop.override {
      amd = false;
      apple = false;
      ascend = false;
      enflame = false;
      intel = true;
      ixml = false;
      metax = false;
      msm = false;
      nvidia = true;
      panfrost = false;
      panthor = false;
      radeon = false;
      rockchip = false;
      tenstorrent = false;
      tpu = false;
      v3d = false;
    };
  };
}
