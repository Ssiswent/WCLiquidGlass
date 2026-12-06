#ifndef WCLIQUIDGLASS_CHAT_REPAIR_POLICY_H
#define WCLIQUIDGLASS_CHAT_REPAIR_POLICY_H

#include <stdbool.h>

typedef struct {
    bool foreground;
    bool keyboard;
    bool observeGeometry;
} WCLiquidGlassChatRepairPolicy;

static inline WCLiquidGlassChatRepairPolicy WCLiquidGlassChatRepairPolicyMake(bool foreground, bool keyboard) {
    return (WCLiquidGlassChatRepairPolicy){foreground, keyboard, foreground || keyboard};
}

#endif
