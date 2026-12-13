export const deviceNoteLimit: number = 160;
export const deviceAnnotationTags: string[] = ['', 'blue', 'green', 'orange', 'red', 'purple'];

export function deviceTagTint(tag: string, dark: boolean, fallback: ResourceColor): ResourceColor {
  switch (tag) {
    case 'blue': return dark ? '#82BFFF' : '#0059A8';
    case 'green': return dark ? '#7CDAA0' : '#17663C';
    case 'orange': return dark ? '#FFC183' : '#974509';
    case 'red': return dark ? '#FF9DA4' : '#A92932';
    case 'purple': return dark ? '#C6ADFF' : '#6943A5';
    default: return fallback;
  }
}

export function deviceTagLabel(tag: string): string {
  switch (tag) {
    case 'blue': return '蓝色';
    case 'green': return '绿色';
    case 'orange': return '橙色';
    case 'red': return '红色';
    case 'purple': return '紫色';
    default: return '默认颜色';
  }
}
