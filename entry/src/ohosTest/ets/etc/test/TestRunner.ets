/**
 * Hypium test runner entry (srcPath of the module.json5 testRunner tag).
 * Registered by the aa test command; onPrepare/onRun are called by the
 * native JsTestRunner.
 */

import { abilityDelegatorRegistry } from '@kit.TestKit';
import { Hypium } from '@ohos/hypium';
import tests from '../../ets/test/List.test';

export default class TestRunner {
  private delegator = abilityDelegatorRegistry.getAbilityDelegator();
  private args = abilityDelegatorRegistry.getArguments();

  onPrepare(): void {
    // Nothing extra to prepare; the delegator is resolved lazily on demand.
  }

  onRun(): void {
    Hypium.hypiumTest(this.delegator, this.args, tests);
  }
}