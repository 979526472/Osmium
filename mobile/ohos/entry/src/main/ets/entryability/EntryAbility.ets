
import { AbilityConstant, Want } from '@kit.AbilityKit'
import { OsmiumBridge } from '../bridge/OsmiumBridge'
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';

export default class EntryAbility extends FlutterAbility {
  private bridge?: OsmiumBridge

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    this.bridge = new OsmiumBridge(this.context, flutterEngine)
    this.bridge.onLink(this.launchWant?.uri)
  }

  onNewWant(want: Want, launchParams: AbilityConstant.LaunchParam): void {
    super.onNewWant(want, launchParams)
    this.bridge?.onLink(want.uri)
  }

  onForeground(): void {
    super.onForeground()
    this.bridge?.backgroundChanged(false)
  }

  onBackground(): void {
    this.bridge?.backgroundChanged(true)
    super.onBackground()
  }

  cleanUpFlutterEngine(flutterEngine: FlutterEngine): void {
    this.bridge?.close()
    this.bridge = undefined
    super.cleanUpFlutterEngine(flutterEngine)
  }
}
