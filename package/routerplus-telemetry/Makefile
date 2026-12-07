include $(TOPDIR)/rules.mk

PKG_NAME:=routerplus-telemetry
PKG_RELEASE:=1
PKG_LICENSE:=proprietary

include $(INCLUDE_DIR)/package.mk

define Package/routerplus-telemetry
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Router+ telemetry and the scripts the agent may run
  PKGARCH:=all
  DEPENDS:=+iw
endef

define Package/routerplus-telemetry/description
 /usr/sbin/routerplus-stats, which prints one JSON object with the router's
 live numbers for the MQTT agent to publish, and /etc/routerplus/scripts, the
 allow-listed scripts the agent may run on a 'script' command. The agent runs a
 script only by name from that directory, so nothing here is reachable except
 through the agent.
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/routerplus-telemetry/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/usr/sbin/routerplus-stats $(1)/usr/sbin/routerplus-stats
	$(INSTALL_DIR) $(1)/etc/routerplus/scripts
	$(INSTALL_BIN) ./files/etc/routerplus/scripts/network-read.sh $(1)/etc/routerplus/scripts/network-read.sh
	$(INSTALL_BIN) ./files/etc/routerplus/scripts/wifi-set.sh $(1)/etc/routerplus/scripts/wifi-set.sh
	$(INSTALL_BIN) ./files/etc/routerplus/scripts/dns-set.sh $(1)/etc/routerplus/scripts/dns-set.sh
	$(INSTALL_BIN) ./files/etc/routerplus/scripts/network-confirm.sh $(1)/etc/routerplus/scripts/network-confirm.sh
	$(INSTALL_BIN) ./files/etc/routerplus/scripts/network-revert-state.sh $(1)/etc/routerplus/scripts/network-revert-state.sh
	$(INSTALL_BIN) ./files/etc/routerplus/scripts/dhcp-leases.sh $(1)/etc/routerplus/scripts/dhcp-leases.sh
	chmod 0700 $(1)/etc/routerplus/scripts/*.sh
endef

$(eval $(call BuildPackage,routerplus-telemetry))
