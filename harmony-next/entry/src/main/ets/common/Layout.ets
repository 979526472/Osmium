import { deviceInfo } from '@kit.BasicServicesKit';

/**
 * Responsive helpers shared by phones, HarmonyOS tablets and HarmonyOS PCs.
 *
 * The app is width-driven rather than device-driven: the same page reflows
 * when a 2in1 window is resized, when a tablet is split-screened or when a
 * foldable unfolds. Device type is only used for the two places where the
 * platform itself needs a hint (orientation locks and the session canvas).
 */
export class Layout {
  static isPhone(): boolean {
    return deviceInfo.deviceType === 'phone';
  }

  static isTablet(): boolean {
    return deviceInfo.deviceType === 'tablet';
  }

  static is2in1(): boolean {
    return deviceInfo.deviceType === '2in1';
  }

  /** Phone/tablet portrait breakpoint, in vp. */
  static isCompact(vpWidth: number): boolean {
    return vpWidth < 600;
  }

  static isMedium(vpWidth: number): boolean {
    return vpWidth >= 600 && vpWidth < 1000;
  }

  static isExpanded(vpWidth: number): boolean {
    return vpWidth >= 1000;
  }

  /** Maximum reading width; keeps single-column pages comfortable on a PC. */
  static contentMax(vpWidth: number): number {
    if (vpWidth >= 1440) {
      return 1180;
    }
    if (vpWidth >= 1000) {
      return 1000;
    }
    return 4000;
  }

  /** Keeps form-like pages (connect, settings) readable on wide screens. */
  static formMax(vpWidth: number): number {
    return vpWidth >= 900 ? 620 : 4000;
  }

  /** Device cards per row. */
  static deviceColumns(vpWidth: number): number {
    if (vpWidth >= 1120) {
      return 3;
    }
    if (vpWidth >= 720) {
      return 2;
    }
    return 1;
  }

  static deviceCardWidth(vpWidth: number): string {
    const columns = Layout.deviceColumns(vpWidth);
    if (columns === 3) {
      return '32%';
    }
    if (columns === 2) {
      return '48.8%';
    }
    return '100%';
  }

  /** Quick-launch tiles per row. */
  static quickColumns(vpWidth: number): number {
    if (vpWidth >= 1180) {
      return 6;
    }
    if (vpWidth >= 900) {
      return 5;
    }
    if (vpWidth >= 640) {
      return 4;
    }
    return 3;
  }

  static quickTileWidth(vpWidth: number): string {
    const columns = Layout.quickColumns(vpWidth);
    if (columns === 6) {
      return '15.6%';
    }
    if (columns === 5) {
      return '18.9%';
    }
    if (columns === 4) {
      return '23.6%';
    }
    return '32%';
  }

  /** Keeps the floating dock compact on wide canvases. */
  static dockMax(vpWidth: number): number {
    if (vpWidth >= 1400) {
      return 560;
    }
    if (vpWidth >= 900) {
      return 620;
    }
    return 4000;
  }

  /** Extra breathing room above content on tablet/PC windows. */
  static topInset(vpWidth: number): number {
    if (vpWidth >= 1000) {
      return 20;
    }
    if (vpWidth >= 720) {
      return 26;
    }
    return 34;
  }
}
