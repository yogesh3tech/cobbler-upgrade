cat > /tmp/bond-block.txt <<'EOF'
## created by createsystems.py. Anaconda writes them as NetworkManager keyfiles.
## Works for both modes in the script: mode=1 (dual) and mode=802.3ad.
#set $ifaces = $getVar('interfaces', {})
#set $nslist = $getVar('name_servers', [])
#if isinstance($nslist, str)
#set $nslist = $nslist.replace(',', ' ').split()
#end if
#set $gw = str($getVar('gateway', '') or '')
#set $fqdn = str($getVar('hostname', '') or '')
#set $bond_count = 0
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
#end if
EOF
wc -l /tmp/bond-block.txt



###

sed -i '/^# Network information/r /tmp/bond-block.txt' rhel103.ks

grep -n -E '^# Network information|^network|^#if \$bond_count|^reboot' rhel103.ks
