#ifndef ARKO_LINUX_AC_LINUX_GEOCLUE_H_
#define ARKO_LINUX_AC_LINUX_GEOCLUE_H_

#include <memory>
#include <string>

namespace device {
class LocationProvider;
}

namespace arko {

std::unique_ptr<device::LocationProvider> CreateLinuxLocationProvider();
void InstallLinuxLocationProvider();
std::string LinuxLocationPermission();

}

#endif
