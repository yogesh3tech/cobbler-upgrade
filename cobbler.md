SIG=$(awk -F'"' '/^signature_path/ {print $2}' /etc/cobbler/settings.yaml); echo "SIG=$SIG"; ls -l "$SIG"


##########
Step 2 

cd /var/lib/cobbler

cp -p "$SIG" "$SIG.bak"

`jq '.breeds.redhat.rhel10 = (.breeds.redhat.rhel9 | .version_file |= sub("\\)(?<s>\\*?)9"; ")\(.s)10"))' "$SIG.bak" > /tmp/sig.new`

jq -r '.breeds.redhat.rhel9.version_file, .breeds.redhat.rhel10.version_file' /tmp/sig.new


python3 - "$SIG.bak" /tmp/sig.new <<'EOF'
import json, re, glob, os, sys
old = json.load(open(sys.argv[1]))['breeds']['redhat']
new = json.load(open(sys.argv[2]))['breeds']['redhat']
print("rhel9 entry unchanged:", old['rhel9'] == new['rhel9'])
r9, r10 = re.compile(new['rhel9']['version_file']), re.compile(new['rhel10']['version_file'])
files = glob.glob('/var/www/cobbler/distro_mirror/*/BaseOS/Packages/redhat-release-*.rpm')
files.append('redhat-release-10.3-0.9.el10_3.x86_64.rpm')   # sample 10.3 name
for f in files:
    b = os.path.basename(f)
    print(f"{b:50} rhel9={bool(r9.match(b))}  rhel10={bool(r10.match(b))}")
EOF



# Cobbler 3.3.4: Add RHEL 10.3 alongside RHEL 9.4 / 9.6
 
Goal: PXE-install RHEL 10.3 (minimal install, `bond0` in mode 1 / active-backup) from the existing Cobbler 3.3.4 server **without changing the existing RHEL 9.4 and 9.6 distros, profiles or systems**.
 
**How to use this runbook**
 
- Run everything as **root**, in **one terminal session**, top to bottom. Step 2 sets a shell variable (`SIG`) that later commands use.
- Each step ends with a ✅ **Check**. Don't move on until it passes.
- Nothing changes the 9.x setup until the `install` command in **Step 2c**, and that change only *adds* a `rhel10` entry.
 
**What gets added (nothing existing is edited)**
 
| Item | Name |
|---|---|
| Signature entry | `rhel10` in `/var/lib/cobbler/distro_signatures.json` |
| Kickstart template | `/var/lib/cobbler/templates/rhel10-minimal-bond.ks` |
| Distro + profile | `rhel-server-10.3-x86_64` |
| Install tree | `/var/www/cobbler/distro_mirror/rhel-server-10.3-x86_64/` |
| Test system | e.g. `ahab-901` |
 
---
 
## Step 0: Prerequisites
 
- Copy the **full RHEL 10.3 DVD ISO** (not the boot ISO) to the Cobbler server, for example `/root/rhel-10.3-x86_64-dvd.iso`.
- Have one test host ready, with iDRAC console access.
 
```bash
rpm -q jq || dnf -y install jq
sha256sum /root/rhel-10.3-x86_64-dvd.iso     # compare with the checksum on the Red Hat download page
```
 
✅ **Check:** the checksum matches.
 
---
 
## Step 1: Backup and baseline (read-only)
 
```bash
cobbler profile list
cobbler distro list
systemctl stop cobblerd
tar czf /root/cobbler-backup-$(date +%F).tgz /etc/cobbler /var/lib/cobbler /var/lib/tftpboot /var/www/cobbler/images
systemctl start cobblerd
for p in $(cobbler profile list); do cobbler profile get-autoinstall --name=$p > /root/ks-before-$p.cfg; done
ls -lh /root/cobbler-backup-*.tgz /root/ks-before-*.cfg
du -sh /var/www/cobbler/distro_mirror/*
df -h /var/www/cobbler/distro_mirror
```
 
✅ **Check:**
 
- The backup tarball exists.
- There's one `ks-before-*.cfg` per profile.
- Free space is at least the ISO size plus 10%.
 
---
 
## Step 2: Add the `rhel10` signature
 
### 2a. Set the path and check for an old backup (read-only)
 
```bash
SIG=$(awk -F'"' '/^signature_path/ {print $2}' /etc/cobbler/settings.yaml); echo "SIG=$SIG"; ls -l "$SIG"
ls -l /var/lib/cobbler/*.bak 2>/dev/null
```
 
> **What this does:** reads the `signature_path` setting from `settings.yaml` and stores it in the shell variable `SIG`. It changes nothing. The variable lives only in this terminal session, so if you open a new SSH session, set it again: `SIG=/var/lib/cobbler/distro_signatures.json`.
 
✅ **Check:**
 
- It prints `SIG=/var/lib/cobbler/distro_signatures.json` and lists that file.
- If a `distro_signatures.json.bak` already exists, use a dated name such as `"$SIG.bak-$(date +%F)"` everywhere below instead of `"$SIG.bak"`.
 
### 2b. Build and test (live files unchanged)
 
```bash
cd /var/lib/cobbler
cp -p "$SIG" "$SIG.bak"
jq '.breeds.redhat.rhel10 = (.breeds.redhat.rhel9
     | .version_file |= sub("\\)(?<s>\\*?)9"; ")\(.s)10"))' "$SIG.bak" > /tmp/sig.new
jq -r '.breeds.redhat.rhel9.version_file, .breeds.redhat.rhel10.version_file' /tmp/sig.new
```
 
```bash
python3 - "$SIG.bak" /tmp/sig.new <<'EOF'
import json, re, glob, os, sys
old = json.load(open(sys.argv[1]))['breeds']['redhat']
new = json.load(open(sys.argv[2]))['breeds']['redhat']
print("rhel9 entry unchanged:", old['rhel9'] == new['rhel9'])
r9, r10 = re.compile(new['rhel9']['version_file']), re.compile(new['rhel10']['version_file'])
files = glob.glob('/var/www/cobbler/distro_mirror/*/BaseOS/Packages/redhat-release-*.rpm')
files.append('redhat-release-10.3-0.9.el10_3.x86_64.rpm')   # sample 10.3 name
for f in files:
    b = os.path.basename(f)
    print(f"{b:50} rhel9={bool(r9.match(b))}  rhel10={bool(r10.match(b))}")
EOF
```
 
> **What this does:**
>
> - Creates a backup, `distro_signatures.json.bak`. Cobbler ignores it, since it reads only `signature_path`.
> - Writes a patched copy to `/tmp/sig.new`, where `rhel10` is a clone of `rhel9` with `9` changed to `10` in the version regex.
> - Tests both regexes against the real `redhat-release` RPMs in your 9.4 and 9.6 trees.
>
> No live file is changed.
 
✅ **Check:** the expected output is
 
```
rhel9 entry unchanged: True
redhat-release-9.4-...rpm     rhel9=True   rhel10=False
redhat-release-9.6-...rpm     rhel9=True   rhel10=False
redhat-release-10.3-...rpm    rhel9=False  rhel10=True
```
 
If any row differs, **stop** and don't run 2c.
 
### 2c. Install (the first live change)
 
```bash
install -m 0644 /tmp/sig.new "$SIG" && restorecon -v "$SIG"
systemctl restart cobblerd && sleep 5 && cobbler signature reload
cobbler signature report --name=redhat | grep -E 'rhel9|rhel10'
cobbler distro list
```
 
✅ **Check:**
 
- The signature report shows both `rhel9` and `rhel10`.
- Both 9.x distros are still listed.
 
> **Undo:** `cp -p "$SIG.bak" "$SIG" && systemctl restart cobblerd`
 
---
 
## Step 3: Create the RHEL 10.3 template (new file only)
 
The `'EOF'` quoting keeps the `$` variables literal, so Cobbler fills them in at render time.
 
```bash
cat > /var/lib/cobbler/templates/rhel10-minimal-bond.ks <<'EOF'
## Cobbler template: RHEL 10.x minimal install, bond0 in active-backup (mode 1)
## Per-system autoinstall_meta: os_disk, bond_slaves, and either bond_ip/bond_netmask/bond_gw/bond_dns
## for static addressing or no bond_ip for DHCP on the bond.
text
url --url=$tree
lang en_US.UTF-8
keyboard us
timezone America/New_York --utc
rootpw --iscrypted $default_password_crypted
selinux --enforcing
firewall --enabled --ssh
 
# --- Disk: touch ONLY the OS disk (data disks are ignored) ---
ignoredisk --only-use=$os_disk
zerombr
clearpart --all --initlabel --drives=$os_disk
autopart --type=lvm
 
# --- Network: bond0, mode 1 (active-backup) ---
#if $getVar('bond_ip','') != ''
network --device=bond0 --bootproto=static --ip=$bond_ip --netmask=$bond_netmask --gateway=$bond_gw --nameserver=$bond_dns --bondslaves=$bond_slaves --bondopts=mode=active-backup,miimon=100 --onboot=yes --hostname=$hostname
#else
network --device=bond0 --bootproto=dhcp --bondslaves=$bond_slaves --bondopts=mode=active-backup,miimon=100 --onboot=yes --hostname=$hostname
#end if
 
reboot
 
%packages
@^minimal-environment
%end
 
%post --log=/root/ks-post.log
#if $getVar('system_name','') != ''
## Tell Cobbler the install finished (turns off netboot when pxe_just_once is enabled)
curl -s -o /dev/null "http://$http_server/cblr/svc/op/nopxe/system/$system_name" || true
#end if
%end
EOF
chmod 0644 /var/lib/cobbler/templates/rhel10-minimal-bond.ks
restorecon -v /var/lib/cobbler/templates/rhel10-minimal-bond.ks
grep -c . /var/lib/cobbler/templates/rhel10-minimal-bond.ks
```
 
✅ **Check:** the file exists, and `grep -c` shows about 37 non-empty lines.
 
**Optional edits**
 
- Change `timezone` if America/New_York is wrong for you.
- RHEL 10 blocks root SSH logins with a password by default. If you need them, change the `rootpw` line to:
  `rootpw --iscrypted --allow-ssh $default_password_crypted`
 
---
 
## Step 4: Import the 10.3 DVD (new distro and profile only)
 
```bash
mkdir -p /mnt/rhel103
mount -o loop,ro /root/rhel-10.3-x86_64-dvd.iso /mnt/rhel103
ls /mnt/rhel103/BaseOS/Packages/redhat-release-*        # expect a redhat-release-10.3 RPM
cobbler import --name=rhel-server-10.3 --arch=x86_64 --path=/mnt/rhel103 \
  --breed=redhat --os-version=rhel10 --autoinstall=rhel10-minimal-bond.ks
umount /mnt/rhel103
```
 
```bash
cobbler distro list
cobbler distro report --name=rhel-server-10.3-x86_64 | grep -Ei 'breed|os version|kernel|initrd|autoinstall meta'
cobbler profile report --name=rhel-server-10.3-x86_64 | grep -Ei 'distribution|autoinstall'
ls /var/www/cobbler/distro_mirror/
```
 
✅ **Check:**
 
- The import ends with `*** TASK COMPLETE ***`.
- The distro shows `os_version: rhel10`, and its kernel and initrd paths point into `distro_mirror/rhel-server-10.3-x86_64/images/pxeboot/`.
- The profile's autoinstall is `rhel10-minimal-bond.ks`.
- Both 9.x distros are still listed.
 
---
 
## Step 5: Collect the test host's details
 
Take these from a 9.x host on the same hardware, or from the target host:
 
```bash
ip -br link                                  # NIC names for the two bond slaves, e.g. ens1f0 ens1f1
ip link show ens1f0 | grep ether             # MAC of the NIC the server PXE-boots from
ls -l /dev/disk/by-path/ | grep -v part      # stable path of the OS disk (not a data disk)
```
 
| Value | Example | Notes |
|---|---|---|
| Hostname (FQDN) | `ahab-901.example.com` | |
| PXE NIC + MAC | `ens1f0` / `AA:BB:CC:DD:EE:01` | Must be one of the two bond slaves |
| Bond slaves | `ens1f0,ens1f1` | |
| OS disk | `/dev/disk/by-path/pci-0000:3b:00.0-scsi-0:2:0:0` | Use by-path or by-id, not `sda` |
| IP / netmask / gateway / DNS | `10.1.2.31` / `255.255.255.0` / `10.1.2.1` / `10.1.0.53,10.1.0.54` | Leave out for DHCP on the bond |
 
---
 
## Step 6: Add the test system (new record only)
 
Follow the same pattern you use for 9.4 hosts. Only `--profile` and `--autoinstall-meta` are new:
 
```bash
cobbler system add --name=ahab-901 --profile=rhel-server-10.3-x86_64 \
  --hostname=ahab-901.example.com \
  --interface=ens1f0 --mac=AA:BB:CC:DD:EE:01 \
  --netboot-enabled=true \
  --autoinstall-meta="os_disk=/dev/disk/by-path/pci-0000:3b:00.0-scsi-0:2:0:0 bond_slaves=ens1f0,ens1f1 bond_ip=10.1.2.31 bond_netmask=255.255.255.0 bond_gw=10.1.2.1 bond_dns=10.1.0.53,10.1.0.54"
cobbler system report --name=ahab-901 | grep -Ei 'profile|hostname|mac|netboot|autoinstall meta'
```
 
> **DHCP on the bond:** leave out `bond_ip`, `bond_netmask`, `bond_gw` and `bond_dns` from `--autoinstall-meta`.
 
✅ **Check:** the report shows the right profile, MAC and meta values.
 
---
 
## Step 7: Render, sync and confirm 9.x is unchanged
 
```bash
cobbler system get-autoinstall --name=ahab-901 > /root/ks-ahab-901.cfg
grep -E '^(url|ignoredisk|clearpart|network|rootpw)' /root/ks-ahab-901.cfg
ksvalidator -l | grep -q RHEL10 && ksvalidator -v RHEL10 /root/ks-ahab-901.cfg || echo "local pykickstart has no RHEL10 profile, skip"
```
 
```bash
cobbler sync
 
for f in /root/ks-before-*.cfg; do p=${f#/root/ks-before-}; p=${p%.cfg}
  cobbler profile get-autoinstall --name=$p | diff -q "$f" - >/dev/null && echo "UNCHANGED  $p" || echo "CHANGED    $p"
done
```
 
✅ **Check:**
 
- `url` points to `.../rhel-server-10.3-x86_64`.
- `ignoredisk` and `clearpart` show **only the OS disk**.
- `network` shows `bond0` with `mode=active-backup`.
- `rootpw` holds a crypted hash and isn't empty.
- Every existing 9.4 and 9.6 profile prints `UNCHANGED`.
 
> `cobbler sync` rebuilds the PXE and DHCP files for all systems. That's normal: it uses the same data, so your 9.x hosts get identical boot entries.
 
---
 
## Step 8: Install the test host
 
1. Open the iDRAC console and set a one-time **PXE boot** from the PXE NIC.
2. On the Cobbler server, watch the kickstart and packages being fetched:
   ```bash
   tail -f /var/log/httpd/access_log | grep -E 'rhel-server-10.3|ahab-901'
   ```
3. On the console, select the `rhel-server-10.3` entry if your menu doesn't pick it automatically.
 
✅ **Check:** the install completes and the host reboots into RHEL 10.3.
 
**If it fails**
 
- Press **Ctrl+Alt+F2** on the console for a shell, then check `/tmp/anaconda.log` and `/tmp/storage.log`.
- If the host uses UEFI Secure Boot and the kernel is rejected, the cause is the Secure Boot chain, not the kickstart.
 
---
 
## Step 9: Verify on the new host
 
```bash
cat /etc/redhat-release                          # Red Hat Enterprise Linux release 10.3
cat /proc/net/bonding/bond0                       # Mode: fault-tolerance (active-backup), both slaves up
nmcli -f NAME,TYPE,DEVICE con show
lsblk                                             # OS on the chosen disk, data disks untouched
```
 
Failover test:
 
```bash
ip link set ens1f0 down; ping -c3 10.1.2.1; ip link set ens1f0 up
grep -i 'active slave' /proc/net/bonding/bond0
```
 
✅ **Check:** the ping keeps working with one slave down, and the active slave switches over.
 
---
 
## Rollback (removes only what was added)
 
```bash
cobbler system remove --name=ahab-901
cobbler profile remove --name=rhel-server-10.3-x86_64
cobbler distro remove --name=rhel-server-10.3-x86_64
rm -rf /var/www/cobbler/distro_mirror/rhel-server-10.3-x86_64
rm -f /var/lib/cobbler/templates/rhel10-minimal-bond.ks
cp -p /var/lib/cobbler/distro_signatures.json.bak /var/lib/cobbler/distro_signatures.json
systemctl restart cobblerd && cobbler sync
```
 
---
 
## Notes for later
 
- **Cobbler RPM updates** (3.3.7 or 3.3.10) ship their own `distro_signatures.json`, which has no `rhel10` entry. After any Cobbler update, re-run **Step 2** before importing another RHEL 10.x DVD. Existing 10.3 distros keep working either way.
- **Adding more 10.3 hosts:** repeat **Steps 5–7** with each host's values.
- **RHEL 10.x point releases** (10.4 and later) use the same `rhel10` signature. Import each one as its own distro, e.g. `--name=rhel-server-10.4`.
 




Quick verification of the import:

bash
cobbler distro report --name=rhel-server-10.3-x86_64 | grep -Ei 'breed|os version|kernel|initrd'
cobbler profile report --name=rhel-server-10.3-x86_64 | grep -Ei 'distribution|autoinstall'
ls -l /var/www/cobbler/images/rhel-server-10.3-x86_64/
findmnt /media/rhel103 || echo "unmounted OK"

✅ Expected:

The distro shows os version: rhel10 and breed: redhat, with its kernel and initrd under distro_mirror/rhel-server-10.3-x86_64/images/pxeboot/.
The profile's autoinstall is rhel103.ks.
images/rhel-server-10.3-x86_64/ contains vmlinuz and initrd.img.

The last line confirms the ISO is unmounted. If it's still mounted, run umount /media/rhel103.

Early template check (no host needed yet). This renders the profile alone, so you should get the DHCP fallback line. It proves the template and your new rhel10_bond_network snippet load without errors:

bash
cobbler profile get-autoinstall --name=rhel-server-10.3-x86_64 > /root/ks-profile-10.3.cfg
grep -nE '^network|^url|^rootpw|ifcfg|[Ee]rror|Traceback' /root/ks-profile-10.3.cfg

✅ Expected:

url --url=http://.../rhel-server-10.3-x86_64
rootpw --iscrypted $6$...
network --bootproto=dhcp
no ifcfg, Error or Traceback lines
Next: Step 5, add the test host

Use your script with a config file that lists only the test host:

bash
python3 createsystems.py <test-config-file> --profile=rhel-server-10.3-x86_64 \
  --slave1=<nic1-name> --slave2=<nic2-name>
cobbler system get-autoinstall --name=<test-host> | grep -E '^network|ifcfg'

Paste the output of the profile check and the system network line here, with any password hashes redacted, and I'll confirm everything before you cobbler sync and PXE-boot the host.






python3 createsystems.py --profile=rhel-server-10.3-x86_64 \
  --netmask=255.255.255.224 \
  --slave1=eno12399np0 --slave2=eno12409np1 \
  <config-file>


      
