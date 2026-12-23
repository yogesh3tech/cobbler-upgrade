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

##########


Step 0: Prerequisites
Copy the full RHEL 10.3 DVD ISO to the Cobbler server, for example /root/rhel-10.3-x86_64-dvd.iso. The boot ISO won't work.
Have one test host ready, with iDRAC console access.
bash
rpm -q jq || dnf -y install jq
sha256sum /root/rhel-10.3-x86_64-dvd.iso     # compare with the checksum on the Red Hat download page

✅ Check: the checksum matches.

Step 1: Backup and baseline (read-only)
bash
cobbler profile list
cobbler distro list
systemctl stop cobblerd
tar czf /root/cobbler-backup-$(date +%F).tgz /etc/cobbler /var/lib/cobbler /var/lib/tftpboot /var/www/cobbler/images
systemctl start cobblerd
for p in $(cobbler profile list); do cobbler profile get-autoinstall --name=$p > /root/ks-before-$p.cfg; done
ls -lh /root/cobbler-backup-*.tgz /root/ks-before-*.cfg
du -sh /var/www/cobbler/distro_mirror/*
df -h /var/www/cobbler/distro_mirror

✅ Check: the backup tarball exists, there's one ks-before-*.cfg per profile, and free space is at least the ISO size plus 10%.

Step 2: Add the rhel10 signature

2a. Set the path and check for an old backup (read-only):

bash
SIG=$(awk -F'"' '/^signature_path/ {print $2}' /etc/cobbler/settings.yaml); echo "SIG=$SIG"; ls -l "$SIG"
ls -l /var/lib/cobbler/*.bak 2>/dev/null

✅ Check: it prints SIG=/var/lib/cobbler/distro_signatures.json and lists that file. If a distro_signatures.json.bak already exists, use a dated name such as $SIG.bak-$(date +%F) everywhere below.

2b. Build and test (live files unchanged):

bash
cd /var/lib/cobbler
cp -p "$SIG" "$SIG.bak"
jq '.breeds.redhat.rhel10 = (.breeds.redhat.rhel9
     | .version_file |= sub("\\)(?<s>\\*?)9"; ")\(.s)10"))' "$SIG.bak" > /tmp/sig.new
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

✅ Check: you see rhel9 entry unchanged: True, the 9.4 and 9.6 rows show rhel9=True rhel10=False, and the 10.3 row shows rhel9=False rhel10=True. If any row differs, stop and send me the output.

2c. Install (this is the first live change):

bash
install -m 0644 /tmp/sig.new "$SIG" && restorecon -v "$SIG"
systemctl restart cobblerd && sleep 5 && cobbler signature reload
cobbler signature report --name=redhat | grep -E 'rhel9|rhel10'
cobbler distro list

✅ Check: the signature report shows both rhel9 and rhel10, and both 9.x distros are still listed.

Step 3: Create the RHEL 10.3 template (new file only)

This is the same content as the rhel10-minimal-bond.ks I sent you earlier, which validated as RHEL10. The 'EOF' quoting keeps the $ variables literal for Cobbler to fill in.

bash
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

✅ Check: the file exists, and grep -c shows about 37 non-empty lines.

Optional edits:

Change timezone if America/New_York is wrong for you.
If you need root SSH logins with a password, change the rootpw line to rootpw --iscrypted --allow-ssh $default_password_crypted. RHEL 10 blocks them by default.
Step 4: Import the 10.3 DVD (new distro and profile only)
bash
mkdir -p /mnt/rhel103
mount -o loop,ro /root/rhel-10.3-x86_64-dvd.iso /mnt/rhel103
ls /mnt/rhel103/BaseOS/Packages/redhat-release-*        # expect a redhat-release-10.3 RPM
cobbler import --name=rhel-server-10.3 --arch=x86_64 --path=/mnt/rhel103 \
  --breed=redhat --os-version=rhel10 --autoinstall=rhel10-minimal-bond.ks
umount /mnt/rhel103

cobbler distro list
cobbler distro report --name=rhel-server-10.3-x86_64 | grep -Ei 'breed|os version|kernel|initrd|autoinstall meta'
cobbler profile report --name=rhel-server-10.3-x86_64 | grep -Ei 'distribution|autoinstall'
ls /var/www/cobbler/distro_mirror/

✅ Check:

The import ends with *** TASK COMPLETE ***.
The distro shows os_version: rhel10, and its kernel and initrd paths point into distro_mirror/rhel-server-10.3-x86_64/images/pxeboot/.
The profile's autoinstall is rhel10-minimal-bond.ks.
Both 9.x distros are still listed.
Step 5: Collect the test host's details

Take these from a 9.x host on the same hardware, or from the target host:

bash
ip -br link                                  # NIC names for the two bond slaves, e.g. ens1f0 ens1f1
ip link show ens1f0 | grep ether             # MAC of the NIC the server PXE-boots from
ls -l /dev/disk/by-path/ | grep -v part      # stable path of the OS disk (not a data disk)

You need:

Hostname (FQDN)
PXE NIC name and MAC. This NIC must be one of the two bond slaves.
The two slave NIC names
OS disk by-path
Static IP, netmask, gateway and DNS, or nothing if you want DHCP on the bond
Step 6: Add the test system (new record only)

Follow the same pattern you use for 9.4 hosts. Only --profile and --autoinstall-meta are new:

bash
cobbler system add --name=ahab-901 --profile=rhel-server-10.3-x86_64 \
  --hostname=ahab-901.example.com \
  --interface=ens1f0 --mac=AA:BB:CC:DD:EE:01 \
  --netboot-enabled=true \
  --autoinstall-meta="os_disk=/dev/disk/by-path/pci-0000:3b:00.0-scsi-0:2:0:0 bond_slaves=ens1f0,ens1f1 bond_ip=10.1.2.31 bond_netmask=255.255.255.0 bond_gw=10.1.2.1 bond_dns=10.1.0.53,10.1.0.54"
cobbler system report --name=ahab-901 | grep -Ei 'profile|hostname|mac|netboot|autoinstall meta'

For DHCP on the bond, leave out bond_ip, bond_netmask, bond_gw and bond_dns.

✅ Check: the report shows the right profile, MAC and meta values.

Step 7: Render, sync and confirm 9.x is unchanged
bash
cobbler system get-autoinstall --name=ahab-901 > /root/ks-ahab-901.cfg
grep -E '^(url|ignoredisk|clearpart|network|rootpw)' /root/ks-ahab-901.cfg
ksvalidator -l | grep -q RHEL10 && ksvalidator -v RHEL10 /root/ks-ahab-901.cfg || echo "local pykickstart has no RHEL10 profile, skip"

cobbler sync

for f in /root/ks-before-*.cfg; do p=${f#/root/ks-before-}; p=${p%.cfg}
  cobbler profile get-autoinstall --name=$p | diff -q "$f" - >/dev/null && echo "UNCHANGED  $p" || echo "CHANGED    $p"
done

✅ Check:

url points to .../rhel-server-10.3-x86_64.
ignoredisk and clearpart show only the OS disk.
network shows bond0 with mode=active-backup.
rootpw holds a crypted hash and isn't empty.
Every existing 9.4 and 9.6 profile prints UNCHANGED.

cobbler sync rebuilds the PXE and DHCP files for all systems, which is normal and uses the same data, so your 9.x hosts get identical boot entries.

Step 8: Install the test host
Open the iDRAC console and set a one-time PXE boot from the PXE NIC.
On the Cobbler server, watch the kickstart and packages being fetched:
bash
tail -f /var/log/httpd/access_log | grep -E 'rhel-server-10.3|ahab-901'
On the console, select the rhel-server-10.3 entry if your menu doesn't pick it automatically.

✅ Check: the install completes and the host reboots into RHEL 10.3.

If it fails, press Ctrl+Alt+F2 on the console for a shell and look at /tmp/anaconda.log and /tmp/storage.log. If it's UEFI with Secure Boot and the kernel is rejected, that's the Secure Boot chain rather than the kickstart; send me the error.

Step 9: Verify on the new host
bash
cat /etc/redhat-release                          # Red Hat Enterprise Linux release 10.3
cat /proc/net/bonding/bond0                       # Mode: fault-tolerance (active-backup), both slaves up
nmcli -f NAME,TYPE,DEVICE con show
lsblk                                             # OS on the chosen disk, data disks untouched
ip link set ens1f0 down; ping -c3 10.1.2.1; ip link set ens1f0 up      # failover test
cat /proc/net/bonding/bond0 | grep -i 'active slave'

✅ Check: the ping keeps working with one slave down, and the active slave switches over.

Rollback (removes only what was added)
bash
cobbler system remove --name=ahab-901
cobbler profile remove --name=rhel-server-10.3-x86_64
cobbler distro remove --name=rhel-server-10.3-x86_64
rm -rf /var/www/cobbler/distro_mirror/rhel-server-10.3-x86_64
rm -f /var/lib/cobbler/templates/rhel10-minimal-bond.ks
cp -p /var/lib/cobbler/distro_signatures.json.bak /var/lib/cobbler/distro_signatures.json
systemctl restart cobblerd && cobbler sync

