import SwiftUI

@main
struct SolarLenzApp: App {
    var body: some Scene {
        WindowGroup { SpikeView() }
    }
}

struct SpikeView: View {
    var body: some View {
        let saturn = try! JSONDecoder().decode(SpaceObject.self, from: Data(##"{"id":"saturn","kind":"planet","name":"Saturn","tagline":"","spoken":"","summary":{"explorer":"","student":"","expert":""},"color":"#E0C68A","physical":{"radiusKm":58232,"axialTiltDeg":26.7,"temperatureC":{"min":-185,"mean":-140,"max":-120}},"rings":[{"name":"C","innerKm":74658,"outerKm":92000,"opacity":0.3},{"name":"B","innerKm":92000,"outerKm":117580,"opacity":0.95},{"name":"A","innerKm":122170,"outerKm":136775,"opacity":0.75}],"layers":[{"name":"Core","outerRadiusFraction":0.5,"color":"#B5651D"},{"name":"Metallic hydrogen","outerRadiusFraction":0.75,"color":"#8899BB"},{"name":"Hydrogen","outerRadiusFraction":1,"color":"#E0C68A"}]}"##.utf8))
        let sun = try! JSONDecoder().decode(SpaceObject.self, from: Data(##"{"id":"sun","kind":"star","name":"Sun","tagline":"","spoken":"","summary":{"explorer":"","student":"","expert":""},"color":"#FFB648"}"##.utf8))
        let earth = try! JSONDecoder().decode(SpaceObject.self, from: Data(##"{"id":"earth","kind":"planet","name":"Earth","tagline":"","spoken":"","summary":{"explorer":"","student":"","expert":""},"color":"#3A6FB0","physical":{"radiusKm":6371,"axialTiltDeg":23.4,"temperatureC":{"min":-89,"mean":15,"max":57}}}"##.utf8))
        VStack(spacing: 2) {
            WorldStage(object: saturn, layer: .interior, lensCentre: CGPoint(x: 230, y: 110), lensRadius: 60)
            WorldStage(object: sun)
            WorldStage(object: earth, layer: nil)
            WorldStage(object: earth, layer: .temperature, lensCentre: CGPoint(x: 230, y: 110), lensRadius: 60)
        }.background(.black)
    }
}
