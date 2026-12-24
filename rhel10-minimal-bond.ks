## rhel10_bond_network: RHEL 10 bond networking for Cobbler systems created by createsystems.py
##
## Called once from the template's network section: $SNIPPET('rhel10_bond_network')
##
## 1. Builds the kickstart "network" line for bond0 from the Cobbler interface records
##    (one "bond" interface + its "bond_slave" interfaces): IP, netmask, gateway, DNS,
##    bonding options, MTU, hostname. Anaconda writes it as NetworkManager keyfiles.
## 2. When a bond was found, adds a %pre check that stops the install if a bond slave
##    name from Cobbler (e.g. em3) does not exist on the host, and a %post section that makes the host behave like a
##    manually built one, and stricter:
##      - autoconnect-ports=1 on the bond, so bringing up bond0 also brings up its ports
##      - renames port profiles from bond0_slave_N to <bond>-<nic> (e.g. bond0-eno12399np0)
##      - deletes every standalone ethernet profile the installer saved (e.g. eno12399np0,
##        enp0s20f0u10u3): only the bond and its ports remain
##      - NetworkManager no-auto-default=*: no NIC gets an automatic DHCP profile, even if
##        bond0 is down or after a reboot
## 3. If the system has no bond records (profile-only render, or menu boot with no system
##    record), it falls back to "network --bootproto=dhcp" and adds no %post changes.
##
#set $ifaces = $getVar('interfaces', {})
#set $nslist = $getVar('name_servers', [])
#if isinstance($nslist, str)
#set $nslist = $nslist.replace(',', ' ').split()
#end if
#set $gw = str($getVar('gateway', '') or '')
#set $fqdn = str($getVar('hostname', '') or '')
#set $bond_count = 0
#set $all_slaves = []
#for $iname in sorted($ifaces.keys())
#set $idata = $ifaces[$iname]
#set $itype = str($idata.get('interface_type', '')).lower().split('.')[-1]
#if $itype == 'bond'
#set $slaves = []
#for $sname in sorted($ifaces.keys())
#set $sdata = $ifaces[$sname]
#if str($sdata.get('interface_type', '')).lower().split('.')[-1] == 'bond_slave' and $sdata.get('interface_master', '') == $iname
#silent $slaves.append($sname)
#end if
#end for
#set $slavestr = ','.join($slaves)
#silent $all_slaves.extend($slaves)
#set $opts = str($idata.get('bonding_opts', '') or 'mode=active-backup miimon=100')
#set $opts = ','.join($opts.split()).replace('mode=1,', 'mode=active-backup,').replace('fail_over_mac=1', 'fail_over_mac=active')
#set $extra = ''
#if str($idata.get('mtu', '')) not in ('', 'None', '0')
#set $extra = $extra + ' --mtu=' + str($idata.get('mtu'))
#end if
#if $fqdn
#set $extra = $extra + ' --hostname=' + $fqdn
#end if
#if $idata.get('static') and $idata.get('ip_address')
#set $ipargs = '--bootproto=static --ip=' + str($idata.get('ip_address')) + ' --netmask=' + str($idata.get('netmask'))
#if $gw
#set $ipargs = $ipargs + ' --gateway=' + $gw
#end if
#if $nslist
#set $ipargs = $ipargs + ' --nameserver=' + ','.join($nslist)
#end if
#else
#set $ipargs = '--bootproto=dhcp'
#end if
network --device=$iname $ipargs --bondslaves=$slavestr --bondopts=$opts --onboot=yes$extra
#set $bond_count = $bond_count + 1
#end if
#end for
#if $bond_count == 0
network --bootproto=dhcp
#else

%pre --erroronfail --log=/tmp/ks-pre-bond.log
BOND_SLAVES="$(' '.join($all_slaves))"
#raw
missing=""
for n in $BOND_SLAVES; do
  [ -e "/sys/class/net/$n" ] || missing="$missing $n"
done
if [ -n "$missing" ]; then
  msg="rhel10_bond_network: bond slave NIC(s) not found on this host:$missing
NICs present: $(ls /sys/class/net | grep -v '^lo$' | tr '\n' ' ')
Fix the interface names in the Cobbler system record (createsystems.py --slave1/--slave2) and PXE-boot again."
  echo "$msg"
  echo "$msg" > /dev/tty1 2>/dev/null
  exit 1
fi
echo "rhel10_bond_network: bond slaves present: $BOND_SLAVES"
#end raw
%end

%post --log=/root/ks-post-bond.log
#raw
NMDIR=/etc/NetworkManager/system-connections
echo "rhel10_bond_network: profiles written by the installer:"
ls -1 "$NMDIR" 2>/dev/null

# 1. Bonds bring up their own ports (same as a manually built host)
for f in "$NMDIR"/*.nmconnection; do
  [ -f "$f" ] || continue
  if grep -q '^type=bond$' "$f" && ! grep -q '^autoconnect-ports=' "$f"; then
    sed -i '/^\[connection\]/a autoconnect-ports=1' "$f"
    echo "rhel10_bond_network: set autoconnect-ports=1 in $f"
  fi
done

# 1b. Name ports like a manually built host: <bond>-<nic> (e.g. bond0-eno12399np0)
#     instead of the installer's bond0_slave_1 / bond0_slave_2
for f in "$NMDIR"/*.nmconnection; do
  [ -f "$f" ] || continue
  ctl=$(grep -m1 -E '^(controller|master)=' "$f" | cut -d= -f2)
  ifn=$(grep -m1 '^interface-name=' "$f" | cut -d= -f2)
  [ -n "$ctl" ] && [ -n "$ifn" ] || continue
  new="$ctl-$ifn"
  sed -i "s/^id=.*/id=$new/" "$f"
  if [ "$f" != "$NMDIR/$new.nmconnection" ]; then
    mv -f "$f" "$NMDIR/$new.nmconnection"
  fi
  chmod 0600 "$NMDIR/$new.nmconnection"
  echo "rhel10_bond_network: port profile $(basename "$f") -> $new"
done

# 2. Keep only bonds and their ports: delete every standalone ethernet profile
#    (installer-created DHCP profiles for eno*, the iDRAC USB NIC, etc.)
for f in "$NMDIR"/*.nmconnection; do
  [ -f "$f" ] || continue
  grep -q '^type=ethernet$' "$f" || continue
  grep -qE '^(controller|master)=' "$f" && continue
  echo "rhel10_bond_network: removing standalone profile $f"
  rm -f "$f"
done

# 3. Never auto-create DHCP profiles for unconfigured NICs (any NIC, now or after reboot)
mkdir -p /etc/NetworkManager/conf.d
cat > /etc/NetworkManager/conf.d/90-no-auto-default.conf <<'NMEOF'
# Added by Cobbler rhel10_bond_network: only explicitly configured profiles (bond0 + ports)
# are used. NICs without a profile stay unconfigured instead of getting DHCP.
[main]
no-auto-default=*
NMEOF
chmod 0644 /etc/NetworkManager/conf.d/90-no-auto-default.conf
echo "rhel10_bond_network: wrote /etc/NetworkManager/conf.d/90-no-auto-default.conf"

echo "rhel10_bond_network: profiles kept:"
ls -1 "$NMDIR" 2>/dev/null
#end raw
%end

#end if
