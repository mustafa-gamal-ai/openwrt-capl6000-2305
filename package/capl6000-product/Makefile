include $(TOPDIR)/rules.mk

PKG_NAME:=capl6000-product
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0

include $(INCLUDE_DIR)/package.mk

define Package/capl6000-product
  SECTION:=base
  CATEGORY:=Base system
  TITLE:=CAPL-6000 Router+ product layer (SSTP client and status-page branding)
  PKGARCH:=all
  DEPENDS:=+sstp-client +ppp +kmod-mppe
endef

define Package/capl6000-product/description
 The Router+ product layer for the CAPL-6000: the SSTP client that dials the
 Router+ concentrator, a waiter that holds the tunnel until the WAN is up and
 the clock has been set from NTP, the WAN hotplug that restarts it, and the
 one-shot hook that brands the status page and the banner and re-applies the
 open management ports by name for a router upgraded with its settings kept.

 The open management ports are also written straight into the shipped
 /etc/config/firewall by the repository's files/ overlay, so they are open
 before the first boot rather than only after it.
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/capl6000-product/install
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/etc/uci-defaults/94-routerplus-openssl-legacy $(1)/etc/uci-defaults/94-routerplus-openssl-legacy
	$(INSTALL_BIN) ./files/etc/uci-defaults/95-routerplus-product $(1)/etc/uci-defaults/95-routerplus-product
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/sstpc-service $(1)/etc/init.d/sstpc-service
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/usr/sbin/routerplus-sstpc-wait $(1)/usr/sbin/routerplus-sstpc-wait
	$(INSTALL_DIR) $(1)/etc/hotplug.d/iface
	$(INSTALL_BIN) ./files/etc/hotplug.d/iface/99-sstpc $(1)/etc/hotplug.d/iface/99-sstpc
	$(INSTALL_DIR) $(1)/lib/upgrade/keep.d
	$(INSTALL_DATA) ./files/lib/upgrade/keep.d/routerplus $(1)/lib/upgrade/keep.d/routerplus
endef

$(eval $(call BuildPackage,capl6000-product))
