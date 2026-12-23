import UIKit

final class Battery: BatterySpec {
  func level() -> Int? {
    let device = UIDevice.current
    device.isBatteryMonitoringEnabled = true
    // Simulators have no battery and report -1.
    return device.batteryLevel < 0 ? nil : Int(device.batteryLevel * 100)
  }
}
