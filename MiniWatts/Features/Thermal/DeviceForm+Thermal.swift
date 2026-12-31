import Foundation

/// What the Thermal page has to admit about the device it runs on.
extension DeviceForm {
    /// Under the map: what is measured on it and what is only drawn.
    var mapCaption: LocalizedStringResource {
        switch self {
        case .phone:
            "The temperatures are measured; the positions are not. iOS reports sensor names and values and no coordinates at all, so each zone is drawn at a fixed spot that follows the usual layout of a recent iPhone — logic board up top behind the cameras, battery through the middle, charge IC by the port. Real layouts differ by model. Read this as a legend for the list below, not as a map of your phone."
        case .tablet:
            "The temperatures are measured; the positions are not. iOS reports sensor names and values and no coordinates at all, so each zone is drawn at a fixed spot that follows the layout of an iPad Pro 11-inch — logic board down the middle between two battery cells, charge IC by the USB-C port. Other iPads are built differently. Read this as a legend for the sensor lists, not as a map of your iPad."
        case .duo:
            "The temperatures are measured; the positions are not. iOS reports sensor names and values and no coordinates at all. The outline is the Duo's foldable shape, but the pins follow a recent iPhone's layout — the Duo's real internal layout isn't published. Read this as a legend for the list below, not as a map of your phone."
        }
    }

    /// Under the sensor lists. Which sensors exist, what they are called and how they are
    /// scaled is different on every model and documented nowhere. Readings outside anything
    /// physical are left out by `TemperatureSummary`, but a value that is wrong and still
    /// looks plausible cannot be caught that way, so the page says so rather than implying
    /// otherwise.
    var sensorCaveat: LocalizedStringResource {
        switch self {
        case .phone:
            "Sensor names and scales differ by iPhone model, and this build was checked on an iPhone Air. Impossible readings stay in Raw data but are left out of derived temperatures; a reading that is merely wrong cannot be spotted that way — if something here looks off for your model, it may well be."
        case .tablet:
            "Sensor names and scales differ between models, and an iPad differs from an iPhone more than most. This build was checked on an iPhone Air; what it knows about iPads comes from one iPad Pro's sensor list. Impossible readings stay in Raw data but are left out of derived temperatures; a reading that is merely wrong cannot be spotted that way — if something here looks off for your iPad, it may well be."
        case .duo:
            "This build hasn't been verified on the iPhone Duo. The outline is the foldable's shape, but the sensor pins follow a recent iPhone's layout — the Duo's real internals aren't published. Impossible readings stay in Raw data but are left out of derived temperatures; a reading that is merely wrong cannot be spotted that way — if something here looks off, it may well be."
        }
    }
}
