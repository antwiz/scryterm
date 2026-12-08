import AppKit
import Testing

@testable import TTYApp

/// The map, the list and the activity strip stay inside the section and
/// never overlap, however short the section is.
@MainActor
@Test(arguments: [40.0, 64, 90, 130, 200, 400, 800])
func theChangesAreasNeverOverlapOrLeaveTheSection(height: Double) {
    let section = CGRect(x: 0, y: 300, width: 320, height: height)
    for files in [0, 5] {
        let areas = ChangesView.areas(in: section, fileCount: files, activity: 46)
        for area in [areas.map, areas.list, areas.activity] where area.height > 0 {
            #expect(area.minY >= section.minY && area.maxY <= section.maxY, "height \(height), \(files) files")
        }
        #expect(areas.map.maxY <= areas.list.minY || areas.list.height == 0)
        if areas.activity.height > 0 {
            #expect(areas.map.maxY <= areas.activity.minY, "height \(height): the map runs under the strip")
            #expect(areas.list.maxY <= areas.activity.minY)
        }
    }
}

@MainActor
@Test func aShortSectionGivesUpTheStripBeforeTheMap() {
    let short = ChangesView.areas(in: CGRect(x: 0, y: 0, width: 320, height: 64), fileCount: 5, activity: 46)
    #expect(short.activity.height == 0)
    #expect(short.map.height > 0)

    let tall = ChangesView.areas(in: CGRect(x: 0, y: 0, width: 320, height: 400), fileCount: 5, activity: 46)
    #expect(tall.activity.height == 46)
    #expect(tall.map.height >= ChangesView.minimumMapHeight)

    // With nothing changed there is no map to make room for.
    let empty = ChangesView.areas(in: CGRect(x: 0, y: 0, width: 320, height: 64), fileCount: 0, activity: 46)
    #expect(empty.activity.height == 46)
}
