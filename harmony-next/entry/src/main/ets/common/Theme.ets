/**
 * Osmium HarmonyOS design tokens.
 *
 * Mirrors the Osmium Android client: pure-black canvas in dark mode, one
 * saturated blue accent, 20vp grouped cards and a floating capsule tab bar.
 * Light mode keeps the same geometry with iOS-style grouped surfaces.
 */
export class C {
  // Accent (the blue used by the Android client).
  static brand: string = '#3D6EF7';
  static brandPressed: string = '#2F5BD8';
  static brandDeep: string = '#1F47B8';
  static brandLight: string = '#6F94FF';
  static cyan: string = '#00C8FF';
  static purple: string = '#7B61FF';
  static pink: string = '#FF5C93';
  static green: string = '#34C759';
  static orange: string = '#FF9F0A';
  static yellow: string = '#F7B500';
  static red: string = '#FF453A';
  static white: string = '#FFFFFF';

  // Surfaces.
  static bg(isDark: boolean): string {
    return isDark ? '#000000' : '#F2F3F5';
  }

  static bgAlt(isDark: boolean): string {
    return isDark ? '#0A0A0A' : '#FFFFFF';
  }

  /** App bar / navigation band behind the status bar. */
  static bar(isDark: boolean): string {
    return isDark ? '#18181A' : '#FFFFFF';
  }

  static card(isDark: boolean): string {
    return isDark ? '#1C1C1E' : '#FFFFFF';
  }

  /** Inputs, chips and pressed rows. */
  static cardSoft(isDark: boolean): string {
    return isDark ? '#2C2C2E' : '#F2F3F5';
  }

  static cardGlass(isDark: boolean): string {
    return isDark ? '#F21C1C1E' : '#F2FFFFFF';
  }

  // Dock material.
  static glass(isDark: boolean): string {
    return isDark ? '#FA1E1E20' : '#FAFFFFFF';
  }

  static glassStroke(isDark: boolean): string {
    return isDark ? '#2EFFFFFF' : '#14182431';
  }

  static glassShadow(isDark: boolean): string {
    return isDark ? '#9E000000' : '#24101828';
  }

  static fill(isDark: boolean): string {
    return isDark ? '#2C2C2E' : '#F2F3F5';
  }

  static fillStrong(isDark: boolean): string {
    return isDark ? '#3A3A3C' : '#E5E6EA';
  }

  // Text hierarchy.
  static text(isDark: boolean): string {
    return isDark ? '#FFFFFF' : '#101114';
  }

  static text2(isDark: boolean): string {
    return isDark ? '#C7C7CC' : '#4A4A4F';
  }

  static text3(isDark: boolean): string {
    return isDark ? '#8E8E93' : '#8A8A8F';
  }

  static text4(isDark: boolean): string {
    return isDark ? '#5A5A5F' : '#B8B8BE';
  }

  static line(isDark: boolean): string {
    return isDark ? '#2A2A2C' : '#E4E4E9';
  }

  static lineStrong(isDark: boolean): string {
    return isDark ? '#3A3A3C' : '#D6D6DB';
  }

  static brandSoft(isDark: boolean): string {
    return isDark ? '#333D6EF7' : '#E8EEFF';
  }

  static greenSoft(isDark: boolean): string {
    return isDark ? '#2634C759' : '#E7F8EA';
  }

  static orangeSoft(isDark: boolean): string {
    return isDark ? '#26FF9F0A' : '#FFF3E0';
  }

  static redSoft(isDark: boolean): string {
    return isDark ? '#26FF453A' : '#FFECEB';
  }

  static purpleSoft(isDark: boolean): string {
    return isDark ? '#267B61FF' : '#F1EDFF';
  }

  static cyanSoft(isDark: boolean): string {
    return isDark ? '#2600C8FF' : '#E6F8FE';
  }

  static yellowSoft(isDark: boolean): string {
    return isDark ? '#26F7B500' : '#FFF8E1';
  }

  static shadowColor(isDark: boolean): string {
    return isDark ? '#59000000' : '#0F000000';
  }

  // Spacing scale.
  static pagePadding: number = 20;
  static gap: number = 12;
  static sectionGap: number = 26;

  // Radius scale.
  static radius: number = 20;
  static radiusSmall: number = 12;
  static radiusLarge: number = 24;
  static radiusFull: number = 999;
}

export class TextStyles {
  static hero: number = 28;
  static title: number = 20;
  static section: number = 17;
  static body: number = 17;
  static body2: number = 15;
  static caption: number = 13;
  static tiny: number = 11;
}
