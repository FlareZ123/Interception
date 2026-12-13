/* User-mode, single-threaded shim for the pinned backend's slot logic.
 * No input reports, hardware, driver install or administrator token involved.
 */
#include <stddef.h>
#include <stdint.h>
#define INTERCEPTION_STATIC
#include "interception.h"

#define _In_
#define _Out_
#define VOID void
typedef uint32_t ULONG;
typedef int32_t NTSTATUS;
typedef const void *WDFDEVICE;
#define STATUS_SUCCESS 0
#define STATUS_DEVICE_NOT_READY (-1)
#define OIB_SLOT_INDEX_NONE ((ULONG)-1)
#define WdfSpinLockAcquire(lock) ((void)0)
#define WdfSpinLockRelease(lock) ((void)0)

static struct { WDFDEVICE FilterDevice; } OibSlotTable[INTERCEPTION_MAX_DEVICE];
static ULONG OibActiveSlotCount = INTERCEPTION_MAX_MOUSE;

#include "assignment.inc"

#define CHECK(test) do { if (!(test)) return __LINE__; } while (0)

int main(void)
{
    int touchpad, receiver[2], cable, extra[INTERCEPTION_MAX_MOUSE];
    ULONG pad, first, second, wired, spare, slots[INTERCEPTION_MAX_MOUSE];
    CHECK(INTERCEPTION_MAX_MOUSE == 10);
    CHECK(OibSlotAssign(&touchpad, &pad) == STATUS_SUCCESS && pad == 0);
    for (unsigned i = 0; i < 10000; ++i) {
        CHECK(OibSlotAssign(&receiver[0], &first) == STATUS_SUCCESS);
        CHECK(OibSlotAssign(&receiver[1], &second) == STATUS_SUCCESS);
        CHECK(first != pad && second != pad && first != second);
        CHECK(first < INTERCEPTION_MAX_MOUSE && second < INTERCEPTION_MAX_MOUSE);
        CHECK(INTERCEPTION_MOUSE(first) <= INTERCEPTION_MAX_DEVICE);
        CHECK(INTERCEPTION_MOUSE(second) <= INTERCEPTION_MAX_DEVICE);
        CHECK(OibSlotAssign(&cable, &wired) == STATUS_SUCCESS);
        CHECK(wired != first && wired != second && wired != pad);
        OibSlotRelease(wired);
        OibSlotRelease(i % 2 ? first : second);
        OibSlotRelease(i % 2 ? second : first);
        CHECK(OibSlotTable[pad].FilterDevice == &touchpad);
    }

    /* A full table must reject another assignment without losing an existing one. */
    for (ULONG i = 1; i < INTERCEPTION_MAX_MOUSE; ++i) {
        CHECK(OibSlotAssign(&extra[i], &slots[i]) == STATUS_SUCCESS && slots[i] == i);
    }
    CHECK(OibSlotAssign(&cable, &spare) == STATUS_DEVICE_NOT_READY);
    CHECK(spare == OIB_SLOT_INDEX_NONE);
    OibSlotRelease(spare);
    for (ULONG i = 1; i < INTERCEPTION_MAX_MOUSE; ++i) {
        CHECK(OibSlotTable[i].FilterDevice == &extra[i]);
    }
    OibSlotRelease(slots[5]);
    CHECK(OibSlotAssign(&cable, &spare) == STATUS_SUCCESS && spare == 5);
    CHECK(OibSlotTable[pad].FilterDevice == &touchpad);
    return 0;
}
