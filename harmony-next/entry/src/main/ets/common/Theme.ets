export class C {
  static brand: string = '#64748B';
  static cream: string = '#FBF8E4';
  static onBrand: string = '#FFFFFF';
  static brandPressed: string = '#536175';
  static brandDeep: string = '#475569';
  static brandLight: string = '#B6C5D7';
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
    return isDark ? '#101C1D' : '#FFFEF6';
  }

  static bgAlt(isDark: boolean): string {
    return isDark ? '#142223' : C.cream;
  }

  /** App bar / navigation band behind the status bar. */
  static bar(isDark: boolean): string {
    return C.bg(isDark);
  }

  static card(isDark: boolean): string {
    return isDark ? '#1B2B2C' : C.cream;
  }

  /** Inputs, chips and pressed rows. */
  static cardSoft(isDark: boolean): string {
    return isDark ? '#243838' : '#F0F4E9';
  }

  static cardGlass(isDark: boolean): string {
    return isDark ? '#F21B2B2C' : '#F2FBF8E4';
  }

  // Dock material.
  static glass(isDark: boolean): string {
    return isDark ? '#FA1B2B2C' : '#FAFBF8E4';
  }

  static glassStroke(isDark: boolean): string {
    return isDark ? '#2EFFFFFF' : '#14182431';
  }

  static glassShadow(isDark: boolean): string {
    return isDark ? '#9E000000' : '#24101828';
  }

  static fill(isDark: boolean): string {
    return C.cardSoft(isDark);
  }

  static fillStrong(isDark: boolean): string {
    return isDark ? '#304341' : '#E7F3EC';
  }

  // Text hierarchy.
  static text(isDark: boolean): string {
    return isDark ? '#F8F5D6' : '#183A38';
  }

  static text2(isDark: boolean): string {
    return isDark ? '#B1C7C3' : '#466360';
  }

  static text3(isDark: boolean): string {
    return isDark ? '#9AAEAB' : '#586D69';
  }

  static text4(isDark: boolean): string {
    return isDark ? '#5A5A5F' : '#B8B8BE';
  }

  static line(isDark: boolean): string {
    return isDark ? '#304341' : '#E8E9D7';
  }

  static lineStrong(isDark: boolean): string {
    return isDark ? '#3A3A3C' : '#D6D6DB';
  }

  static brandText(isDark: boolean): string {
    return isDark ? C.brandLight : C.brandDeep;
  }

  static brandSoft(isDark: boolean): string {
    return isDark ? '#293548' : '#E6E9EC';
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
