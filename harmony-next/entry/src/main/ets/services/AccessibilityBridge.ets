import { AccessibilityElement, AccessibilityExtensionContext, GesturePath, GesturePoint } from '@kit.AccessibilityKit';
import { commonEventManager } from '@kit.BasicServicesKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** Event the UI uses to ask the accessibility process for a synthetic gesture. */
export const HOST_INPUT_EVENT: string = 'org.osmiumremote.host.input';

/**
 * Bridge between the ArkUI pages and the accessibility extension.
 *
 * HarmonyOS only allows third-party apps to synthesize touches through an
 * AccessibilityExtensionAbility that the user has explicitly enabled in
 * Settings. The extension runs in its own process, so the pages cannot call
 * into it directly: they publish a common event and the extension replays the
 * gesture with `injectGestureSync`.
 */
export class AccessibilityBridge {
  private static ctx: AccessibilityExtensionContext | null = null;
  private static subscriber: commonEventManager.CommonEventSubscriber | null = null;

  static attach(ctx: AccessibilityExtensionContext): void {
    AccessibilityBridge.ctx = ctx;
    AppStorage.setOrCreate('a11yConnected', true);
    AccessibilityBridge.subscribe();
    hilog.info(0x0000, 'OsmiumA11y', 'extension connected');
  }

  static detach(): void {
    AccessibilityBridge.unsubscribe();
    AccessibilityBridge.ctx = null;
    AppStorage.setOrCreate('a11yConnected', false);
    hilog.info(0x0000, 'OsmiumA11y', 'extension disconnected');
  }

  static isReady(): boolean {
    return AccessibilityBridge.ctx !== null;
  }

  private static subscribe(): void {
    if (AccessibilityBridge.subscriber !== null) {
      return;
    }
    const options: commonEventManager.CommonEventSubscribeInfo = { events: [HOST_INPUT_EVENT] };
    const subscriber = commonEventManager.createSubscriberSync(options);
    AccessibilityBridge.subscriber = subscriber;
    commonEventManager.subscribe(subscriber, (err: BusinessError, data: commonEventManager.CommonEventData) => {
      if (err) {
        return;
      }
      AccessibilityBridge.dispatch(data);
    });
  }

  private static unsubscribe(): void {
    const subscriber = AccessibilityBridge.subscriber;
    AccessibilityBridge.subscriber = null;
    if (subscriber !== null) {
      try {
        commonEventManager.unsubscribe(subscriber);
      } catch (e) {
      }
    }
  }

  private static dispatch(data: commonEventManager.CommonEventData): void {
    const parameters = data.parameters;
    if (parameters === undefined) {
      return;
    }
    const kind = parameters['kind'] as string;
    const x = Number(parameters['x']);
    const y = Number(parameters['y']);
    if (kind === 'swipe') {
      const toX = Number(parameters['toX']);
      const toY = Number(parameters['toY']);
      const duration = Number(parameters['duration']);
      AccessibilityBridge.swipe(x, y, toX, toY, duration === 0 ? 260 : duration);
    } else if (kind === 'longpress') {
      const duration = Number(parameters['duration']);
      AccessibilityBridge.longPress(x, y, duration === 0 ? 650 : duration);
    } else if (kind === 'text') {
      const text = parameters['text'] as string;
      AccessibilityBridge.setText(text);
    } else {
      AccessibilityBridge.tap(x, y);
    }
  }

  /** Injects a real tap at display coordinates (px). */
  static tap(x: number, y: number): boolean {
    const ctx = AccessibilityBridge.ctx;
    if (ctx === null) {
      return false;
    }
    try {
      const path = new GesturePath(120);
      const point = new GesturePoint(x, y);
      point.positionX = x;
      point.positionY = y;
      path.points = [point];
      path.durationTime = 120;
      ctx.injectGestureSync(path);
      hilog.info(0x0000, 'OsmiumA11y', 'tap %{public}d,%{public}d', x, y);
      return true;
    } catch (e) {
      hilog.warn(0x0000, 'OsmiumA11y', 'tap failed: %{public}s', (e as Error).message);
      return false;
    }
  }

  /** Injects a drag/swipe between two display points (px). */
  static swipe(fromX: number, fromY: number, toX: number, toY: number, durationMs: number = 260): boolean {
    const ctx = AccessibilityBridge.ctx;
    if (ctx === null) {
      return false;
    }
    try {
      const path = new GesturePath(durationMs);
      const points: GesturePoint[] = [];
      const steps = 6;
      for (let i = 0; i <= steps; i++) {
        const t = i / steps;
        const p = new GesturePoint(fromX + (toX - fromX) * t, fromY + (toY - fromY) * t);
        p.positionX = fromX + (toX - fromX) * t;
        p.positionY = fromY + (toY - fromY) * t;
        points.push(p);
      }
      path.points = points;
      path.durationTime = durationMs;
      ctx.injectGestureSync(path);
      return true;
    } catch (e) {
      hilog.warn(0x0000, 'OsmiumA11y', 'swipe failed: %{public}s', (e as Error).message);
      return false;
    }
  }

  /** Injects a held pointer, which the system turns into a long-press/context menu. */
  static longPress(x: number, y: number, durationMs: number = 650): boolean {
    const ctx = AccessibilityBridge.ctx;
    if (ctx === null) {
      return false;
    }
    try {
      const path = new GesturePath(durationMs);
      const point = new GesturePoint(x, y);
      point.positionX = x;
      point.positionY = y;
      path.points = [point];
      path.durationTime = durationMs;
      ctx.injectGestureSync(path);
      return true;
    } catch (e) {
      hilog.warn(0x0000, 'OsmiumA11y', 'long press failed: %{public}s', (e as Error).message);
      return false;
    }
  }

  /**
   * Replaces the text of the focused editable element. HarmonyOS does not let
   * a regular app inject raw key events, but the accessibility API can set the
   * focused field's text, which covers IME-style typing from the controller.
   */
  static setText(text: string): void {
    const ctx = AccessibilityBridge.ctx;
    if (ctx === null || text.length === 0) {
      return;
    }
    ctx.getFocusElement().then((element: AccessibilityElement) => {
      const params: Record<string, string> = { 'setText': text };
      element.performAction('setText', params).catch((err: BusinessError) => {
        hilog.warn(0x0000, 'OsmiumA11y', 'setText rejected: %{public}s', err.message);
      });
    }).catch((err: BusinessError) => {
      hilog.warn(0x0000, 'OsmiumA11y', 'setText focus error: %{public}s', err.message);
    });
  }
}

/** Publishes a gesture request to the accessibility process. */
export function requestHostTap(x: number, y: number): Promise<boolean> {
  return new Promise<boolean>((resolve: (value: boolean) => void) => {
    const options: commonEventManager.CommonEventPublishData = {
      parameters: {
        'kind': 'tap',
        'x': x,
        'y': y
      }
    };
    try {
      commonEventManager.publish(HOST_INPUT_EVENT, options, (err: BusinessError) => {
        resolve(err === null || err === undefined);
      });
    } catch (e) {
      resolve(false);
    }
  });
}

export function requestHostLongPress(x: number, y: number): Promise<boolean> {
  return new Promise<boolean>((resolve: (value: boolean) => void) => {
    const options: commonEventManager.CommonEventPublishData = {
      parameters: {
        'kind': 'longpress',
        'x': x,
        'y': y,
        'duration': 650
      }
    };
    try {
      commonEventManager.publish(HOST_INPUT_EVENT, options, (err: BusinessError) => {
        resolve(err === null || err === undefined);
      });
    } catch (e) {
      resolve(false);
    }
  });
}

export function requestHostSwipe(fromX: number, fromY: number, toX: number, toY: number,
  durationMs: number = 260): Promise<boolean> {
  return new Promise<boolean>((resolve: (value: boolean) => void) => {
    const options: commonEventManager.CommonEventPublishData = {
      parameters: {
        'kind': 'swipe',
        'x': fromX,
        'y': fromY,
        'toX': toX,
        'toY': toY,
        'duration': durationMs
      }
    };
    try {
      commonEventManager.publish(HOST_INPUT_EVENT, options, (err: BusinessError) => {
        resolve(err === null || err === undefined);
      });
    } catch (e) {
      resolve(false);
    }
  });
}

export function requestHostText(text: string): Promise<boolean> {
  return new Promise<boolean>((resolve: (value: boolean) => void) => {
    const options: commonEventManager.CommonEventPublishData = {
      parameters: {
        'kind': 'text',
        'text': text
      }
    };
    try {
      commonEventManager.publish(HOST_INPUT_EVENT, options, (err: BusinessError) => {
        resolve(err === null || err === undefined);
      });
    } catch (e) {
      resolve(false);
    }
  });
}
