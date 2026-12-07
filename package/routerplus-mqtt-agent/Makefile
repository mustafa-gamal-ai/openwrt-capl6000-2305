include $(TOPDIR)/rules.mk

PKG_NAME:=routerplus-mqtt-agent
PKG_RELEASE:=1
PKG_LICENSE:=proprietary

include $(INCLUDE_DIR)/package.mk

define Package/routerplus-mqtt-agent
  SECTION:=net
  CATEGORY:=Network
  TITLE:=Router+ MQTT command agent
  PKGARCH:=all
  DEPENDS:=+mosquitto-client-ssl +ca-bundle
endef

define Package/routerplus-mqtt-agent/description
 The Router+ command agent: subscribes to routerplus/<gatewayId>/cmd and
 answers on routerplus/<gatewayId>/result over TLS, using the broker login
 and CA that the Router+ server writes into /etc/routerplus/mqtt.conf during
 onboarding. Nothing is provisioned at build time; with no config file the
 agent exits 2 and procd gives up after five respawns.
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/routerplus-mqtt-agent/install
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/usr/sbin/routerplus-mqtt-agent $(1)/usr/sbin/routerplus-mqtt-agent
	chmod 0700 $(1)/usr/sbin/routerplus-mqtt-agent
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/routerplus-mqtt $(1)/etc/init.d/routerplus-mqtt
	$(INSTALL_DIR) $(1)/etc/routerplus
endef

$(eval $(call BuildPackage,routerplus-mqtt-agent))
