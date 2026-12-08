#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/IOPM.h>

// Expose the SDK's function-like macro to Swift.
static const uint32_t lidStateChangeMessage = kIOPMMessageClamshellStateChange;
