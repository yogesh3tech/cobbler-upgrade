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
es. Put the 49 lines in their own snippet file, and add just one line to rhel103.ks. That's how your template already handles everything else ($SNIPPET('partition_select_plan'), $SNIPPET('publickey_root') and so on). The logic is the same, it just lives in a separate file.

What you get:

rhel103.ks stays short and readable.
Any future RHEL 10.x template can reuse the same snippet with one line.
9.x is unaffected, because only templates that call the new snippet use it.
Steps

1. If you already inserted the block into rhel103.ks, undo that first:

bash
cd /var/lib/cobbler/templates
cp -p rhel103.ks.bak3 rhel103.ks

2. Find the snippets directory (normally /var/lib/cobbler/snippets):

bash
grep autoinstall_snippets_dir /etc/cobbler/settings.yaml
ls /var/lib/cobbler/snippets/ | head

3. Create the snippet from the block. If /tmp/bond-block.txt already exists with 49 lines, copy it. If not, create it first with the cat > /tmp/bond-block.txt <<'EOF' ... EOF command from my last message.

bash
ls /var/lib/cobbler/snippets/rhel10_bond_network 2>/dev/null && echo "NAME TAKEN - stop"
install -m 0644 /tmp/bond-block.txt /var/lib/cobbler/snippets/rhel10_bond_network
restorecon -v /var/lib/cobbler/snippets/rhel10_bond_network
wc -l /var/lib/cobbler/snippets/rhel10_bond_network        # expect 49

The first line just confirms the name isn't already in use.

4. Add the one line to rhel103.ks, under # Network information:

bash
cd /var/lib/cobbler/templates
cp -p rhel103.ks rhel103.ks.bak4
sed -i "/^# Network information/a \$SNIPPET('rhel10_bond_network')" rhel103.ks
grep -n -A2 '^# Network information' rhel103.ks

✅ Expected:

NN:# Network information
NN:$SNIPPET('rhel10_bond_network')
NN:##$SNIPPET('network_config')

Template section after the change:

# Network information
$SNIPPET('rhel10_bond_network')
##$SNIPPET('network_config')
# Reboot after installation
reboot
Verifying

The template now shows only the snippet line, so check the rendered output once the test host exists:

bash
cobbler system get-autoinstall --name=<test-host> | grep -E '^network|ifcfg'

✅ Expected: one network --device=bond0 ... --bondslaves=... --bondopts=mode=active-backup,... line, and nothing mentioning ifcfg.

Keep the snippet file with your Cobbler config, in your backups or a Git repo. A Cobbler RPM update won't overwrite it, since it isn't one of the bundled snippets, but it's now part of your 10.x build.
