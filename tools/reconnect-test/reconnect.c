/* Single-threaded KMDF lifetime shim. No actual devices, input data or special rights. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define INTERCEPTION_STATIC
#include "interception.h"

#define CHECK(test) do { if (!(test)) { fprintf(stderr, "Line %d: %s\n", __LINE__, #test); exit(1); } } while (0)
#ifndef _In_
#define _In_
#define _Inout_
#define _Out_
#endif
#define VOID void
typedef uint32_t ULONG;
typedef int32_t NTSTATUS;
typedef struct FakeDevice *WDFDEVICE, *PWDFDEVICE_INIT, *WDFOBJECT;
typedef void *WDFDRIVER;
typedef struct { ULONG SlotIndex; } Context, *POIB_MOU_FILTER_CONTEXT, *POIB_KBD_FILTER_CONTEXT;
typedef struct { void (*EvtDeviceSelfManagedIoCleanup)(WDFDEVICE); } WDF_PNPPOWER_EVENT_CALLBACKS;
typedef struct { void (*EvtCleanupCallback)(WDFOBJECT); } WDF_OBJECT_ATTRIBUTES;
typedef struct { int EvtIoInternalDeviceControl; } WDF_IO_QUEUE_CONFIG;
struct FakeDevice {
    Context context;
    WDF_PNPPOWER_EVENT_CALLBACKS pnp;
    WDF_OBJECT_ATTRIBUTES attrs;
    int fail_queue;
};

#define STATUS_SUCCESS 0
#define STATUS_DEVICE_NOT_READY (-1)
#define NT_SUCCESS(value) ((value) >= 0)
#define OIB_SLOT_INDEX_NONE ((ULONG)-1)
#define UNREFERENCED_PARAMETER(x) ((void)(x))
#define WdfFdoInitSetFilter(x) ((void)(x))
#define WdfDeviceInitSetDeviceType(x,y) ((void)(x))
#define WDF_PNPPOWER_EVENT_CALLBACKS_INIT(x) memset((x), 0, sizeof(*(x)))
#define WdfDeviceInitSetPnpPowerEventCallbacks(d,c) ((d)->pnp = *(c))
#define WDF_OBJECT_ATTRIBUTES_INIT_CONTEXT_TYPE(x,t) memset((x), 0, sizeof(*(x)))
#define WDF_IO_QUEUE_CONFIG_INIT_DEFAULT_QUEUE(x,t) memset((x), 0, sizeof(*(x)))
#define OibMouEvtInternalDeviceControl 1
#define OibKbdEvtInternalDeviceControl 1
#define WdfIoQueueCreate(d,q,a,b) ((void)(q), (d)->fail_queue ? STATUS_DEVICE_NOT_READY : STATUS_SUCCESS)
#define OibGetMouFilterContext(d) (&(d)->context)
#define OibGetKbdFilterContext(d) (&(d)->context)
static int locked;
#define WdfSpinLockAcquire(lock) do { CHECK(!locked); locked = 1; } while (0)
#define WdfSpinLockRelease(lock) do { CHECK(locked); locked = 0; } while (0)

static NTSTATUS WdfDeviceCreate(PWDFDEVICE_INIT *init, WDF_OBJECT_ATTRIBUTES *attrs, WDFDEVICE *device)
{
    *device = *init;
    (*device)->attrs = *attrs;
    *init = NULL;
    return STATUS_SUCCESS;
}

static struct { WDFDEVICE FilterDevice; } OibSlotTable[INTERCEPTION_MAX_DEVICE];
static ULONG OibActiveSlotCount = INTERCEPTION_MAX_MOUSE;
void OibSlotRelease(WDFDEVICE);
void OibMouEvtFilterDeviceCleanup(WDFOBJECT);
void OibKbdEvtFilterDeviceCleanup(WDFOBJECT);

#include "assignment.inc"

static void arrive(WDFDEVICE dev, ULONG index)
{
    memset(dev, 0, sizeof(*dev));
    CHECK(ADD_DEVICE(NULL, dev) == STATUS_SUCCESS);
    CHECK(dev->context.SlotIndex == index);
    CHECK(dev->attrs.EvtCleanupCallback && dev->pnp.EvtDeviceSelfManagedIoCleanup);
    if (index != OIB_SLOT_INDEX_NONE) CHECK(OibSlotTable[index].FilterDevice == dev);
    CHECK(!locked);
}

static void remove_device(WDFDEVICE dev)
{
    dev->pnp.EvtDeviceSelfManagedIoCleanup(dev);
    dev->attrs.EvtCleanupCallback(dev);
    CHECK(!locked);
}

int main(void)
{
    struct FakeDevice pad, receiver[2], cable, new_owner, failed, extra[INTERCEPTION_MAX_MOUSE];
    _Static_assert(INTERCEPTION_MAX_MOUSE == 10 && INTERCEPTION_MAX_KEYBOARD == 10,
                   "Tests require the standard Interception API split");
    arrive(&pad, 0);

    /* A failed queue leaves a zeroed device context. Slot 0 belongs to the pad. */
    memset(&failed, 0, sizeof(failed));
    failed.fail_queue = 1;
    CHECK(ADD_DEVICE(NULL, &failed) == STATUS_DEVICE_NOT_READY);
    CHECK(failed.attrs.EvtCleanupCallback != NULL);
    failed.attrs.EvtCleanupCallback(&failed);
    CHECK(OibSlotTable[0].FilterDevice == &pad);

    for (unsigned i = 0; i < 10000; ++i) {
        unsigned first = i % 2, other = 1 - first;
        arrive(&receiver[0], 1);
        arrive(&receiver[1], 2);
        arrive(&cable, 3);
        /* Remove an interface while a reference delays final object cleanup. */
        receiver[first].pnp.EvtDeviceSelfManagedIoCleanup(&receiver[first]);
        arrive(&new_owner, first + 1);
        receiver[first].attrs.EvtCleanupCallback(&receiver[first]);
        CHECK(OibSlotTable[first + 1].FilterDevice == &new_owner);
        CHECK(OibSlotTable[other + 1].FilterDevice == &receiver[other]);
        remove_device(&new_owner);
        remove_device(&receiver[other]);
        /* Fallback when only object cleanup runs. */
        cable.attrs.EvtCleanupCallback(&cable);
        CHECK(OibSlotTable[0].FilterDevice == &pad);
    }
    for (ULONG i = 1; i < INTERCEPTION_MAX_MOUSE; ++i) arrive(&extra[i], i);
    arrive(&cable, OIB_SLOT_INDEX_NONE);
    remove_device(&cable);
    for (ULONG i = 1; i < INTERCEPTION_MAX_MOUSE; ++i) CHECK(OibSlotTable[i].FilterDevice == &extra[i]);
    remove_device(&extra[5]);
    arrive(&cable, 5);
    CHECK(INTERCEPTION_MOUSE(cable.context.SlotIndex) <= INTERCEPTION_MAX_DEVICE);
    CHECK(OibSlotTable[0].FilterDevice == &pad);
    remove_device(&pad);
    remove_device(&cable);
    for (ULONG i = 1; i < INTERCEPTION_MAX_MOUSE; ++i) {
        if (i != 5) remove_device(&extra[i]);
    }
    OibActiveSlotCount = 0;
    arrive(&cable, OIB_SLOT_INDEX_NONE);
    remove_device(&cable);
    for (ULONG i = 0; i < INTERCEPTION_MAX_MOUSE; ++i) CHECK(!OibSlotTable[i].FilterDevice);
    return 0;
}
