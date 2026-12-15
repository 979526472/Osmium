import { connection } from '@kit.NetworkKit'
import { BinaryMessenger } from '@ohos/flutter_ohos'
import { Events, values } from './Channels'

export class NetworkObserver {
  private events: Events
  private watcher?: connection.NetConnection
  private route?: string
  private generation = 0
  private timer = -1

  constructor(bus: BinaryMessenger) {
    this.events = new Events(bus, 'com.osmium.mobile/vpn_status', () => this.start(), () => this.stop())
  }

  private start(): void {
    this.stop()
    const watcher = connection.createNetConnection()
    this.watcher = watcher
    const changed = (): void => {
      if (this.watcher !== watcher) return
      const current = ++this.generation
      clearTimeout(this.timer)
      this.timer = setTimeout(() => this.refresh(current), 120)
    }
    watcher.on('netAvailable', changed)
    watcher.on('netLost', changed)
    watcher.on('netCapabilitiesChange', changed)
    watcher.on('netConnectionPropertiesChange', changed)
    watcher.register(() => changed())
  }

  private async refresh(current: number): Promise<void> {
    let route = ''
    let vpn = false
    try {
      const network = await connection.getDefaultNet()
      const capabilities = await connection.getNetCapabilities(network)
      const properties = await connection.getConnectionProperties(network)
      vpn = capabilities.bearerTypes.includes(connection.NetBearType.BEARER_VPN)
      const addresses = properties.linkAddresses.map((item: connection.LinkAddress) => item.address.address).sort()
      route = [network.netId.toString(), properties.interfaceName, capabilities.bearerTypes.slice().sort().join(','),
        addresses.join(',')].join('/')
    } catch {
      route = 'offline'
    }
    if (current !== this.generation || route === this.route) return
    const changed = this.route !== undefined
    this.route = route
    this.events.send(values({ 'vpn': vpn, 'changed': changed }))
  }

  private stop(): void {
    this.generation++
    clearTimeout(this.timer)
    this.route = undefined
    const previous = this.watcher
    this.watcher = undefined
    previous?.unregister(() => {})
  }

  close(): void {
    this.events.close()
  }
}
