import { AccessibilityEvent, AccessibilityExtensionAbility } from '@kit.AccessibilityKit';
import { AccessibilityBridge } from '../services/AccessibilityBridge';

/**
 * Entry point for the "鸿蒙被控" pointer bridge. HarmonyOS starts this
 * extension once the user enables Osmium under Settings → Accessibility.
 */
export default class OsmiumAccessibilityExtAbility extends AccessibilityExtensionAbility {
  onConnect(): void {
    AccessibilityBridge.attach(this.context);
  }

  onDisconnect(): void {
    AccessibilityBridge.detach();
  }

  onAccessibilityEvent(event: AccessibilityEvent): void {
  }

  onKeyEvent(): boolean {
    return false;
  }
}
