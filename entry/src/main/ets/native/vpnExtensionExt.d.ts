/**
 * Shadow declaration for `@ohos.net.vpnExtension`.
 *
 * The platform library (communication_netmanager_ext, frameworks/js/napi/
 * vpnext) exports more than the public SDK d.ts declares:
 *
 *   updateVpnAuthorizedState(bundleName) - the authorization hook the system
 *   vpndialog app calls after the user approves/rejects a VPN request. It
 *   upserts the settingsdata record KEYWORD=<bundleName>[_userId] VALUE="1"
 *   at datashare:///com.ohos.settingsdata/entry/settingsdata/SETTINGSDATA
 *   ?Proxy=true&key=vpnext_mode (columns KEYWORD/VALUE).
 *
 * The emulator image ships com.ohos.settingsdata but no com.ohos.vpndialog,
 * so AmneziaWG calls this itself to pre-authorize its own extension; on a
 * full device the dialog sets the flag and this call is a harmless no-op
 * upsert.
 *
 * Source of truth: communication_netmanager_ext
 *   frameworks/js/napi/vpnext/src/vpn_module_ext.cpp (UpdateVpnAuthorize)
 *   frameworks/js/napi/vpnext/include/vpn_connection_ext.h
 *     (UPDATE_VPN_AUTHORIZE = "updateVpnAuthorizedState")
 *
 * This file re-declares the whole module (the ArkTS compiler lets an ambient
 * `declare module` shadow the SDK's file-based declaration) so the extra
 * export is visible; the LinkAddress/RouteInfo/NetAddress/Want/VpnExtension-
 * Context stand-ins are structurally identical to the real @ohos.net.
 * connection / @ohos.app.ability types, so existing call sites keep compiling.
 */
declare module '@ohos.net.vpnExtension' {
  /** Stand-in for Want (loose: the real Want is a structural superset). */
  interface Want {
    deviceId?: string;
    bundleName?: string;
    abilityName?: string;
    parameters?: Record<string, Object>;
  }

  /**
   * Stand-in for VpnExtensionContext (loose: any context object is
   * assignable; the real type comes from @ohos.app.ability.VpnExtension-
   * Ability). The single optional member only exists to satisfy ArkTS's
   * "some properties in common" structural check — ExtensionContext has
   * resourceManager, so any context shape is accepted.
   */
  interface VpnExtensionContext {
    resourceManager?: object;
  }

  namespace vpnExtension {
    /** Stand-in for connection.NetAddress (family is optional, 1=v4 2=v6). */
    export interface NetAddress {
      address: string;
      family?: number;
    }

    /** Stand-in for connection.LinkAddress. */
    export interface LinkAddress {
      address: NetAddress;
      prefixLength: number;
    }

    /** Stand-in for connection.RouteInfo. */
    export interface RouteInfo {
      interface: string;
      destination: LinkAddress;
      gateway: NetAddress;
      hasGateway: boolean;
      isDefaultRoute: boolean;
      isExcludedRoute?: boolean;
    }

    /** Stand-in for the VpnConfig configuration object. */
    export interface VpnConfig {
      vpnId?: string;
      addresses: Array<LinkAddress>;
      routes?: Array<RouteInfo>;
      dnsAddresses?: Array<string>;
      mtu?: number;
      isIPv4Accepted?: boolean;
      isIPv6Accepted?: boolean;
      isInternal?: boolean;
      isBlocking?: boolean;
      trustedApplications?: Array<string>;
      blockedApplications?: Array<string>;
    }

    /** Stand-in for the VpnConnection instance. */
    export interface VpnConnection {
      create(config: VpnConfig): Promise<number>;
      generateVpnId(): Promise<string>;
      protect(socketFd: number): Promise<void>;
      destroy(): Promise<void>;
      destroy(vpnId: string): Promise<void>;
      protectProcessNet(): Promise<void>;
    }

    function startVpnExtensionAbility(want: Want): Promise<void>;
    function stopVpnExtensionAbility(want: Want): Promise<void>;
    function createVpnConnection(context: VpnExtensionContext): VpnConnection;

    /**
     * Writes the VPN authorization flag for `bundleName` (the vpndialog's
     * hook; callable from the VPN app itself to pre-authorize its extension).
     *
     * @param bundleName - the bundle being authorized (or the dialog's own
     *        bundleName + "**vpndialog**" when the dialog marks itself).
     * @returns true when the datashare record was written.
     */
    function updateVpnAuthorizedState(bundleName: string): boolean;
  }

  export default vpnExtension;
}