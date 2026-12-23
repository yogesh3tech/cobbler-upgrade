SIG=$(awk -F'"' '/^signature_path/ {print $2}' /etc/cobbler/settings.yaml); echo "SIG=$SIG"; ls -l "$SIG"


Step 2, revised: build and test without installing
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





1. Back up and take a baseline

systemctl stop cobblerd
tar czf /root/cobbler-backup-$(date +%F).tgz /etc/cobbler /var/lib/cobbler /var/lib/tftpboot
systemctl start cobblerd
P94=<your-9.4-profile-name>
cobbler profile get-autoinstall --name=$P94 > /root/ks-9.4-before.cfg
df -h /var/www/cobbler          # the 10.3 DVD import needs ~12 GB free


2. Add the rhel10 signature (rhel9 stays untouched)

Your 3.3.4 file may differ slightly from the 3.3.10 one I tested against, so look at the rhel9 regex first:

grep signature_path /etc/cobbler/settings.yaml     # normally /var/lib/cobbler/distro_signatures.json
dnf -y install jq
cd /var/lib/cobbler
jq -r .breeds.redhat.rhel9.version_file distro_signatures.json   # expect "...)*9[\\.-]+..."


Patch a copy, check it, and only then swap it in:

cp -p distro_signatures.json distro_signatures.json.bak
jq '.breeds.redhat.rhel10 = (.breeds.redhat.rhel9
     | .version_file |= sub("\\)\\*9\\["; ")*10["))' distro_signatures.json.bak > /tmp/sig.new \
 && jq -e '.breeds.redhat.rhel10.version_file != .breeds.redhat.rhel9.version_file' /tmp/sig.new \
 && install -m 0644 /tmp/sig.new distro_signatures.json && restorecon -v distro_signatures.json
systemctl restart cobblerd && cobbler signature reload
cobbler signature report --name=redhat | grep -E 'rhel9|rhel10'


The middle check prints true. Its job is to stop a rhel10 entry with the same regex as rhel9 from going in, because that entry would also match 9.x ISOs. If it prints false, nothing is replaced. In that case send me the rhel9 regex and I'll adjust the command.


3. Install the new template

Copy rhel10-minimal-bond.ks to the server, then:

install -m 0644 rhel10-minimal-bond.ks /var/lib/cobbler/templates/
restorecon -v /var/lib/cobbler/templates/rhel10-minimal-bond.ks

The template is self-contained and uses no shared snippets, so your 9.4 snippets can't break it, and it can't break them.

Install: @^minimal-environment, LVM autopart, SELinux enforcing, firewall with SSH, root password from your Cobbler default_password_crypted.
Disks: it uses only the OS disk (ignoredisk --only-use), so data disks are never wiped.
Network: bond0 in mode=active-backup,miimon=100 (mode 1), static IP or DHCP.
Finish: at the end it tells Cobbler the install is done, so pxe_just_once still works.
Timezone: set to America/New_York. Edit it if that's wrong for you.


4. Import the RHEL 10.3 DVD

Use the full DVD ISO, not the boot ISO:

mkdir -p /mnt/rhel103 && mount -o loop,ro rhel-10.3-x86_64-dvd.iso /mnt/rhel103
cobbler import --name=rhel-10.3 --arch=x86_64 --path=/mnt/rhel103 \
  --breed=redhat --os-version=rhel10 --autoinstall=rhel10-minimal-bond.ks
umount /mnt/rhel103
cobbler distro report --name=rhel-10.3-x86_64 | grep -Ei 'os version|kernel|initrd'
cobbler profile report --name=rhel-10.3-x86_64 | grep -i autoinstall


The import creates distro and profile rhel-10.3-x86_64 and copies the tree to /var/www/cobbler/distro_mirror/. --autoinstall keeps the new profile off the stock sample.ks, which still has the removed auth command.

5. Add a test host

Add it the same way you add 9.4 hosts. The only differences are --profile and --autoinstall-meta:

cobbler system add --name=ahab-901 --profile=rhel-10.3-x86_64 \
  --hostname=ahab-901.example.com \
  --interface=ens1f0 --mac=AA:BB:CC:DD:EE:01 \
  --netboot-enabled=true \
  --autoinstall-meta="os_disk=/dev/disk/by-path/pci-0000:3b:00.0-scsi-0:2:0:0 bond_slaves=ens1f0,ens1f1 bond_ip=10.1.2.31 bond_netmask=255.255.255.0 bond_gw=10.1.2.1 bond_dns=10.1.0.53,10.1.0.54"


Fill these in per host:

--mac: the NIC the server PXE-boots from. It must be one of the two bond slaves.
os_disk: I'd use a /dev/disk/by-path or by-id name rather than sda. On boxes with many drives, sda can land on a data disk. A 9.4 host on the same hardware will show the right path (ls -l /dev/disk/by-path).
bond_slaves: the interface names. Take them from a 9.4 host on the same hardware. Predictable naming should give RHEL 10 the same names, but check this on the first host.
DHCP on the bond: leave out bond_ip, bond_netmask, bond_gw and bond_dns. The bond takes the first slave's MAC.

6. Render, sync and confirm 9.4 is unchanged

cobbler system get-autoinstall --name=ahab-901 | grep -E '^(url|network|ignoredisk|clearpart)'
cobbler sync
cobbler profile get-autoinstall --name=$P94 | diff /root/ks-9.4-before.cfg - && echo "9.4 unchanged"

cobbler sync regenerates PXE and DHCP files for every system. That's routine and uses the same data, so your 9.4 hosts get identical boot entries.

7. Install and verify

PXE-boot the host and watch the iDRAC console. On the Cobbler server, run tail -f /var/log/httpd/access_log | grep rhel-10.3 to see the kickstart and packages being fetched.

After the install, check the bond, then test failover by downing the active slave and confirming the ping keeps going:

cat /proc/net/bonding/bond0        # Mode: fault-tolerance (active-backup), both slaves up
nmcli -f NAME,TYPE,DEVICE con show
ip link set ens1f0 down; ping -c3 10.1.2.1; ip link set ens1f0 up


Things to watch
Root SSH: RHEL 10 blocks root SSH logins with a password by default. If you need them, change the template line to rootpw --iscrypted --allow-ssh $default_password_crypted, or log in on the console or with a key.
UEFI Secure Boot: Cobbler boots the RHEL 10.3 kernel through the RHEL 9 grub on your Cobbler host. If the kernel is rejected on the first host, the Secure Boot chain is the cause. The kickstart isn't.
Signature resets: a future Cobbler RPM update can replace distro_signatures.json. If 10.x imports start failing after an update, re-run step 2.
Rollback

This removes only what was added:

cobbler system remove --name=ahab-901
cobbler profile remove --name=rhel-10.3-x86_64
cobbler distro remove --name=rhel-10.3-x86_64
cp -p /var/lib/cobbler/distro_signatures.json.bak /var/lib/cobbler/distro_signatures.json
systemctl restart cobblerd && cobbler sync



