import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def test_transport_state_machine(tmp_path):
    exe = tmp_path / "policy"
    subprocess.run([os.environ.get("CC", "cc"), "-std=c11", "-Wall", "-Wextra", "-Werror",
                    "-I", ROOT / "ios/transport", "-x", "c", "-", "-o", exe], input=r"""
#include <assert.h>
#include "XGRoute.h"
int main(void) {
    XGRoute route = {0};
    XGStream s = {0};
    assert(XGSelect(&s, XGDirect));
    assert(!XGSelect(&s, XGConnected));
    assert(!XGReceived(&s, &route));
    assert(!XGFailed(&s, &route, true, true));
    s = (XGStream){0};
    assert(XGSelect(&s, XGClosed));
    assert(!XGSelect(&s, XGDirect));
    for (int attempt = 0; attempt < 2; ++attempt) {
        assert(!XGUseDirect(&route));
        s = (XGStream){0};
        assert(XGSelect(&s, XGConnected));
        assert(!XGSelect(&s, XGDirect));
        assert(!XGFailed(&s, &route, true, true));
        assert(XGFirstWrite(&s));
        assert(!XGFirstWrite(&s));
        assert(XGFailed(&s, &route, true, true));
        assert(!XGFailed(&s, &route, true, false));
        assert(!XGReceived(&s, &route));
    }
    assert(XGUseDirect(&route));
    assert(!XGUseDirect(&route));
    s = (XGStream){0};
    assert(XGSelect(&s, XGConnected));
    assert(XGFirstWrite(&s));
    assert(XGBeginProbe(&s, 1));
    assert(!XGBeginProbe(&s, 2));
    assert(XGReceived(&s, &route));
    assert(!route.retriedMedia && !XGFailed(&s, &route, true, true));
    assert(XGBeginProbe(&s, 3));
    assert(!XGFinishProbe(&s, 1));
    assert(XGFinishProbe(&s, 3));
    assert(!XGFinishProbe(&s, 3));
    assert(XGBeginProbe(&s, 4));
    assert(XGFailed(&s, &route, false, false));
    assert(!XGFinishProbe(&s, 4));
    assert(!XGUseDirect(&route));
    // The socket already returned getState for an empty account. The next
    // write sees a black hole without a path change or a close frame.
    s = (XGStream){0};
    assert(XGSelect(&s, XGConnected));
    assert(XGArmSilence(&s, 1));
    assert(XGReceived(&s, &route));
    assert(XGArmSilence(&s, 2));
    assert(!XGArmSilence(&s, 3));
    assert(!XGSilenceDue(&s, 1));
    assert(XGSilenceDue(&s, 2));
    assert(XGBeginProbe(&s, 4));
    assert(!XGBeginProbe(&s, 5)); // concurrent wake
    assert(XGFinishProbe(&s, 4));
    assert(XGFailed(&s, &route, false, false));
    assert(!XGFailed(&s, &route, false, false));
    assert(!XGUseDirect(&route)); // reconnect via WSS
    // First update after Wi-Fi -> LTE wins over the foreground ping.
    s = (XGStream){0};
    assert(XGSelect(&s, XGConnected));
    assert(XGArmSilence(&s, 6));
    assert(XGBeginProbe(&s, 7));
    assert(XGReceived(&s, &route));
    assert(!XGFinishProbe(&s, 7));
    assert(!XGSilenceDue(&s, 6));
    assert(XGArmSilence(&s, 8));
    assert(XGFailed(&s, &route, false, false));
    assert(!XGSilenceDue(&s, 8));
    assert(!XGArmSilence(&s, 9));
    s = (XGStream){0};
    assert(XGSelect(&s, XGConnected));
    assert(XGFailed(&s, &route, false, false));
    assert(XGUseDirect(&route));
    XGRead read = {0};
    assert(!XGRequest(&read, SIZE_MAX, 0, 100));
    assert(!XGRequest(&read, 0, 0, 100));
    assert(XGRequest(&read, 100, -3, 100));
    assert(!XGRequest(&read, 1, 2, 100) && read.tag == -3);
    assert(XGPartial(&read, 3) == 3 && !XGPartial(&read, 3));
    assert(XGPartial(&read, 99) == 96 && !XGPartial(&read, 107));
    return 0;
}
""", text=True, check=True, timeout=30)
    subprocess.run([exe], check=True, timeout=5)
