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
