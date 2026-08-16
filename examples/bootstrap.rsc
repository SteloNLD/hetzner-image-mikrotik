# Golden-image bootstrap for MikroTik CHR on Hetzner Cloud.
#
# Imported once when the golden image is built, then baked into the snapshot.
# Its job is to make a router cloned from this image bring ITSELF up with no
# external input: a unique system id, MTU 1450 on every NIC, DHCP everywhere,
# and -- if it has a public interface -- NAT out of it. Ansible or a human then
# layers routing policy on top; nothing here has to run for the box to be
# reachable, and an edge is already forwarding on its own.

# --- one-time hardening (runs at build; baked into the image) --------------
/ip service disable telnet,ftp,www,api,api-ssl
/ip service set ssh port=22

# Neighbour discovery and MAC access default on; not wanted on a cloud router.
/ip neighbor discovery-settings set discover-interface-list=none
/tool mac-server set allowed-interface-list=none
/tool mac-server mac-winbox set allowed-interface-list=none
/tool bandwidth-server set enabled=no

# CHR ships a CPE-oriented default firewall; clear it so real policy applies cleanly.
/ip firewall filter remove [find]
/ip firewall nat remove [find]

/system note set show-at-login=no

# --- reconcile: idempotent, at boot and every minute -----------------------
# Hetzner private NICs stay no-link until MTU is 1450, and the NIC order/name is
# not fixed, so every ethernet gets a DHCP client and an MTU derived from the
# address it ends up holding. A NIC holding a PUBLIC (non-RFC1918) address is
# the WAN edge: 1500, masqueraded, and owner of the default route; anything else
# sits at 1450. Deciding MTU per NIC in ONE pass matters -- a pass that floors
# every NIC at 1450 and a later pass that lifts the WAN to 1500 would fight each
# other on every tick. Every write is guarded, so re-runs are no-ops and a
# network attached later is picked up within a minute. It only adds; it does not
# tear config down if a NIC goes away. https://docs.hetzner.com/cloud/networks/faq/
/system script add name=reconcile source={
  :foreach i in=[/interface/ethernet/find] do={
    :local n [/interface/ethernet/get $i name]
    # Added with stock settings so a NIC is routable the moment it binds -- the
    # WAN must not sit without a default route waiting to be recognised. A NIC
    # later CONFIRMED private is demoted below instead. (Hetzner's private DHCP
    # answers gateway=none, so it never competes for the default route anyway;
    # the demotion is belt-and-braces for a network that does offer one.)
    :if ([:len [/ip/dhcp-client/find where interface=$n]] = 0) do={
      /ip/dhcp-client/add interface=$n disabled=no
    }
    # An address-less NIC is assumed private and pulled to 1450, which is what
    # gives a Hetzner private NIC link in the first place.
    :local target 1450
    :foreach a in=[/ip/address/find where interface=$n] do={
      :local full [/ip/address/get $a address]
      # IPv4 only; an IPv6 address contains ":" and would break the octet parse.
      :if ([:typeof [:find $full ":"]] = "nil") do={
        :local ip [:pick $full 0 [:find $full "/"]]
        :local o1 [:tonum [:pick $ip 0 [:find $ip "."]]]
        :local tail [:pick $ip ([:find $ip "."] + 1) [:len $ip]]
        :local o2 [:tonum [:pick $tail 0 [:find $tail "."]]]
        :local private false
        :if ($o1 = 10) do={ :set private true }
        :if ($o1 = 127) do={ :set private true }
        :if ($o1 = 169 and $o2 = 254) do={ :set private true }
        :if ($o1 = 172 and $o2 >= 16 and $o2 <= 31) do={ :set private true }
        :if ($o1 = 192 and $o2 = 168) do={ :set private true }
        :if (!$private) do={ :set target 1500 }
      }
    }
    :if ([/interface/ethernet/get $i mtu] != $target) do={
      /interface/ethernet/set $i mtu=$target
    }
    :if ($target = 1500) do={
      # Public edge: re-promote if an earlier pass demoted it, and masquerade.
      :if ([:len [/ip/dhcp-client/find where interface=$n and add-default-route=no]] > 0) do={
        /ip/dhcp-client/set [find where interface=$n] add-default-route=yes use-peer-dns=yes
      }
      :if ([:len [/ip/firewall/nat/find where action=masquerade and out-interface=$n]] = 0) do={
        /ip/firewall/nat/add chain=srcnat action=masquerade out-interface=$n
      }
    } else={
      # Demote only once the NIC HOLDS an address and it proved private. An
      # address-less NIC is still unknown -- demoting it on sight is what would
      # strand the WAN before it binds.
      :if ([:len [/ip/address/find where interface=$n]] > 0 and [:len [/ip/dhcp-client/find where interface=$n and add-default-route=yes]] > 0) do={
        /ip/dhcp-client/set [find where interface=$n] add-default-route=no use-peer-dns=no
      }
    }
  }
}
/system scheduler add name=reconcile start-time=startup interval=1m on-event="/system/script/run reconcile"

# --- firstboot: mint a unique system id, then self-destruct -----------------
# A snapshot clones the source router's system id, and MikroTik licensing is
# keyed to it, so each clone must mint its own on first boot. The scheduler
# removes ITSELF before regenerating (generate-new-id can bounce the box) so
# this can never loop; the regen is wrapped so an unsupported command only logs
# rather than aborting. A fresh id means free tier -- licence an edge AFTER
# deploy against its new id, and never bake a paid licence into the image.
/system scheduler add name=firstboot start-time=startup on-event={
  /system/scheduler/remove [find name=firstboot]
  :do { /system/license/generate-new-id } on-error={ :log warning "firstboot: generate-new-id failed or unsupported" }
}
