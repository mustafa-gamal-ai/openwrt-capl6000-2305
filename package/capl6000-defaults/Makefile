include $(TOPDIR)/rules.mk

PKG_NAME:=capl6000-defaults
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0

include $(INCLUDE_DIR)/package.mk

define Package/capl6000-defaults
  SECTION:=base
  CATEGORY:=Base system
  TITLE:=CAPL-6000 board defaults (uspot on br-lan)
  PKGARCH:=all
  DEPENDS:=+uspot
endef

define Package/capl6000-defaults/description
 Board-specific defaults for the Hanbit CAPL-6000: point uspot at the client
 facing 'lan' interface (device br-lan) so per-client ratelimiting has a device
 name it can shape, and give the board a LAN address that is not 192.168.1.1,
 the subnet most ISP modems already use.
endef

define Package/capl6000-defaults/conffiles
/etc/config/capl6000
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/capl6000-defaults/install
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/capl6000 $(1)/etc/config/capl6000
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/etc/uci-defaults/90-capl6000-uspot $(1)/etc/uci-defaults/90-capl6000-uspot
	$(INSTALL_BIN) ./files/etc/uci-defaults/91-capl6000-captive $(1)/etc/uci-defaults/91-capl6000-captive
	$(INSTALL_DIR) $(1)/etc/board.d
	$(INSTALL_BIN) ./files/etc/board.d/99-capl6000-lan $(1)/etc/board.d/99-capl6000-lan
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/usr/sbin/capl6000-uspot-bind $(1)/usr/sbin/capl6000-uspot-bind
	$(INSTALL_BIN) ./files/usr/sbin/capl6000-client-network $(1)/usr/sbin/capl6000-client-network
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/capl6000-client-network $(1)/etc/init.d/capl6000-client-network
	$(INSTALL_DIR) $(1)/etc/hotplug.d/iface
	$(INSTALL_BIN) ./files/etc/hotplug.d/iface/80-capl6000-uspot $(1)/etc/hotplug.d/iface/80-capl6000-uspot
endef

$(eval $(call BuildPackage,capl6000-defaults))
