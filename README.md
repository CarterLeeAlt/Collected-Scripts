# Collected-Scripts

仅修改自用 dd vps


wget --no-check-certificate -qO DD-InstallNET-DebianUbuntu.sh \
  'https://gh-proxy.com/https://raw.githubusercontent.com/CarterLeeAlt/Collected-Scripts/main/DD-InstallNET-DebianUbuntu.sh' \
&& bash DD-InstallNET-DebianUbuntu.sh \
  -debian 12 \
  -hostname "vmserver" \
  --cloudkernel "0" \
  -password "xxx"
