## rhel10_bond_network: RHEL 10 bond networking for Cobbler systems created by createsystems.py
##
## Called once from the template's network section:  $SNIPPET('rhel10_bond_network')
##
## How it works
##  - Reads the Cobbler interface records (one "bond" interface + its "bond_slave" interfaces):
##    IP, netmask, gateway, DNS, bonding options, MTU, hostname, and each slave's MAC address.
##  - %pre finds the bond NICs on the host BY MAC ADDRESS, whatever the kernel calls them
##    (eno12399np0, ens1f0, enp59s0f0, em3, ...). The interface names stored in Cobbler
##    (e.g. em3/em4 from createsystems.py defaults) do not need to match. A slave with no MAC
##    in Cobbler is looked up by its name instead.
##  - %pre writes the bond "network" line with the real names to /tmp/rhel10-bond-network.ks,
##    which the kickstart loads with %include. If a NIC is not found, the install stops in the
##    first minute with a clear message on the console (nothing on disk is touched).
##  - %post makes the installed host behave like a manually built one, and stricter:
##      - autoconnect-ports=1 on the bond, so bringing up the bond also brings up its ports
##      - port profiles renamed from bond0_slave_N to <bond>-<nic> (e.g. bond0-eno12399np0)
##      - every standalone ethernet profile the installer saved is deleted
##      - NetworkManager no-auto-default=*: no NIC ever gets an automatic DHCP profile
##  - No bond records (profile-only render, or menu boot without a system record):
##    falls back to "network --bootproto=dhcp" with no %pre/%post changes.
##
#set $ifaces = $getVar('interfaces', {})
#set $nslist = $getVar('name_servers', [])
#if isinstance($nslist, str)
#set $nslist = $nslist.replace(',', ' ').split()
#end if
#set $gw = str($getVar('gateway', '') or '')
#set $fqdn = str($getVar('hostname', '') or '')
#set $bonds = []
#for $iname in sorted($ifaces.keys())
#set $idata = $ifaces[$iname]
#if str($idata.get('interface_type', '')).lower().split('.')[-1] == 'bond'
#set $members = []
#for $sname in sorted($ifaces.keys())
#set $sdata = $ifaces[$sname]
#if str($sdata.get('interface_type', '')).lower().split('.')[-1] == 'bond_slave' and $sdata.get('interface_master', '') == $iname
#set $smac = str($sdata.get('mac_address', '') or '').strip().lower()
#if $smac
#silent $members.append($smac)
#else
#silent $members.append($sname)
#end if
#end if
#end for
#set $opts = str($idata.get('bonding_opts', '') or 'mode=active-backup miimon=100')
#set $opts = ','.join($opts.split()).replace('mode=1,', 'mode=active-backup,').replace('fail_over_mac=1', 'fail_over_mac=active')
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
#set $netargs = $ipargs + ' --bondopts=' + $opts + ' --onboot=yes'
#if str($idata.get('mtu', '')) not in ('', 'None', '0')
#set $netargs = $netargs + ' --mtu=' + str($idata.get('mtu'))
#end if
#if $fqdn
#set $netargs = $netargs + ' --hostname=' + $fqdn
#end if
#silent $bonds.append(($iname, ' '.join($members), $netargs))
#end if
#end for
#if len($bonds) == 0
network --bootproto=dhcp
#else
%include /tmp/rhel10-bond-network.ks

%pre --erroronfail --log=/tmp/ks-pre-bond.log
#raw
OUT=/tmp/rhel10-bond-network.ks
: > "$OUT"
FAILED=""
# resolve_bond <bond> "<mac-or-name> <mac-or-name> ..." "<network args>"
resolve_bond() {
  bond="$1"; members="$2"; netargs="$3"; names=""
  for m in $members; do
    found=""
    case "$m" in
      *:*:*:*:*:*)   # a MAC address: find the physical NIC that has it
        for d in /sys/class/net/*; do
          [ -e "$d/device" ] || continue
          addr=$(tr 'A-Z' 'a-z' < "$d/address" 2>/dev/null)
          if [ "$addr" = "$m" ]; then found=$(basename "$d"); break; fi
        done ;;
      *)             # no MAC in Cobbler: use the interface name as given
        [ -e "/sys/class/net/$m" ] && found="$m" ;;
    esac
    if [ -n "$found" ]; then
      echo "rhel10_bond_network: $bond port $m -> $found"
      names="$names${names:+,}$found"
    else
      echo "rhel10_bond_network: $bond port $m NOT FOUND on this host"
      FAILED="$FAILED $bond:$m"
    fi
  done
  echo "network --device=$bond $netargs --bondslaves=$names" >> "$OUT"
}
#end raw
#for $b in $bonds
resolve_bond '$b[0]' '$b[1]' '$b[2]'
#end for
#raw
if [ -n "$FAILED" ]; then
  msg="rhel10_bond_network: bond NIC(s) not found on this host:$FAILED
NICs present (name = MAC):
$(for d in /sys/class/net/*; do [ -e "$d/device" ] && echo "  $(basename "$d") = $(cat "$d/address")"; done)
Fix the MAC addresses in the Cobbler system record (createsystems.py config file) and PXE-boot again."
  echo "$msg"
  echo "$msg" > /dev/tty1 2>/dev/null
  exit 1
fi
echo "rhel10_bond_network: generated $OUT:"
cat "$OUT"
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

# 2. Name ports <bond>-<nic> (e.g. bond0-eno12399np0) instead of bond0_slave_N
for f in "$NMDIR"/*.nmconnection; do
  [ -f "$f" ] || continue
  ctl=$(grep -m1 -E '^(controller|master)=' "$f" | cut -d= -f2)
  ifn=$(grep -m1 '^interface-name=' "$f" | cut -d= -f2)
  [ -n "$ctl" ] && [ -n "$ifn" ] || continue
  new="$ctl-$ifn"
  sed -i "s/^id=.*/id=$new/" "$f"
  [ "$f" != "$NMDIR/$new.nmconnection" ] && mv -f "$f" "$NMDIR/$new.nmconnection"
  chmod 0600 "$NMDIR/$new.nmconnection"
  echo "rhel10_bond_network: port profile $(basename "$f") -> $new"
done

# 3. Keep only bonds and their ports: delete every standalone ethernet profile
for f in "$NMDIR"/*.nmconnection; do
  [ -f "$f" ] || continue
  grep -q '^type=ethernet$' "$f" || continue
  grep -qE '^(controller|master)=' "$f" && continue
  echo "rhel10_bond_network: removing standalone profile $f"
  rm -f "$f"
done

# 4. Never auto-create DHCP profiles for unconfigured NICs
mkdir -p /etc/NetworkManager/conf.d
cat > /etc/NetworkManager/conf.d/90-no-auto-default.conf <<'NMEOF'
# Added by Cobbler rhel10_bond_network: only explicitly configured profiles (the bond and
# its ports) are used. NICs without a profile stay unconfigured instead of getting DHCP.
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
