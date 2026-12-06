#include "../WCLiquidGlassChatRepairPolicy.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    for (int foreground = 0; foreground <= 1; ++foreground) {
        for (int keyboard = 0; keyboard <= 1; ++keyboard) {
            WCLiquidGlassChatRepairPolicy policy =
                WCLiquidGlassChatRepairPolicyMake(foreground, keyboard);
            assert(policy.foreground == (foreground != 0));
            assert(policy.keyboard == (keyboard != 0));
            assert(policy.observeGeometry == ((foreground | keyboard) != 0));
            printf("foreground=%d keyboard=%d shared-geometry=%d: PASS\n",
                   foreground, keyboard, policy.observeGeometry);
        }
    }
    return 0;
}
