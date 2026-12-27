@Builder
export function Icon(symbol: Resource, size: number, tint: ResourceColor) {
  SymbolGlyph(symbol)
    .fontSize(size)
    .fontColor([tint])
    .fontWeight(FontWeight.Medium)
    .accessibilityLevel('no')
}

@Builder
export function IconButton(symbol: Resource, label: string, tint: ResourceColor, bg: ResourceColor, action: () => void) {
  Button({ type: ButtonType.Circle }) {
    Icon(symbol, 21, tint)
  }
  .width(44).height(44).backgroundColor(bg).accessibilityText(label).onClick(action)
}

@Builder
export function Pill(symbol: Resource, label: string, fill: ResourceColor, tint: ResourceColor, action: () => void) {
  Button({ type: ButtonType.Capsule }) {
    Row({ space: 6 }) {
      Icon(symbol, 17, tint)
      Text(label).fontSize(15).fontWeight(FontWeight.Medium).fontColor(tint).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .padding({ left: 18, right: 18 })
  }
  .height(46).backgroundColor(fill).onClick(action)
}

@Builder
export function Empty(icon: Resource, title: string, detail: string) {
  Column({ space: 11 }) {
    Icon(icon, 40, $r('app.color.accent'))
    Text(title).fontSize(21).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink')).textAlign(TextAlign.Center)
    Text(detail).fontSize(14).fontColor($r('app.color.sub')).lineHeight(22).textAlign(TextAlign.Center)
      .constraintSize({ maxWidth: 340 })
  }
  .width('100%').padding({ top: 52, bottom: 20, left: 22, right: 22 })
}

@Builder
export function Notice(message: string, action: string, retry: () => void) {
  Row({ space: 8 }) {
    Icon($r('sys.symbol.exclamationmark_triangle'), 17, $r('app.color.sub'))
    Text(message).fontSize(14).fontColor($r('app.color.sub')).lineHeight(21).layoutWeight(1)
    Button(action).fontSize(14).fontColor($r('app.color.accent')).backgroundColor(Color.Transparent)
      .height(44).onClick(retry)
  }
  .padding({ left: 14, top: 4, bottom: 4, right: 2 }).width('100%').borderRadius(16).backgroundColor($r('app.color.soft'))
}
