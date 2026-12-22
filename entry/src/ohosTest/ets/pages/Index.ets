/**
 * Minimal page for the ohosTest module (the test runner drives tests through
 * TestAbility; this page only satisfies the pages profile).
 */

@Entry
@Component
struct Index {
  build() {
    Column() {
      Text('AmneziaWG Tests')
        .fontSize(18)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }
}