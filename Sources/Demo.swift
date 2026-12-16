import AppKit

extension Shelf {
    func addSamples() {
        let examples = [
            ("Notes", "Saturday market\n\nPeaches, sourdough, fresh basil, and a bunch of sunflowers."),
            ("Safari", "https://example.com/field-notes"),
            ("Xcode", "let palette = [\n    Color.indigo,\n    Color.mint,\n    Color.orange\n]"),
            ("TextEdit", "A quiet morning by the coast. Fog lifting from the water, one sailboat on the horizon."),
            ("Calendar", "Design review\nThursday, 10–11 AM\nStudio B"),
            ("Notes", "Weekend route\n\n01   Lakeside trail\n02   Old lighthouse\n03   Bakery"),
            ("Safari", "https://example.org/recipes/lemon-tart"),
            ("Pages", "Good typography starts with a comfortable reading size."),
            ("Xcode", "struct Trail {\n    let name: String\n    let distance: Double\n}"),
            ("Mail", "Thanks for sending the sketches. Let’s try the second version."),
            ("Notes", "Studio palette\n\n#2357D2   Ocean\n#F7C167   Sand"),
            ("Safari", "https://example.com/gallery"),
            ("Reminders", "Pick up library books\nWater the plants\nReturn spare keys"),
            ("TextEdit", "A small collection of things worth saving."),
            ("Notes", "Reading list\n\nThe Night Sky\nThe Art of Walking\nField Guide to Ferns"),
            ("Safari", "https://example.org/reference"),
            ("Calendar", "Morning walk • 8:30 AM"),
            ("Notes", "1 part lemon juice\n2 parts orange juice\nSparkling water to taste"),
            ("Xcode", "print(42)"),
            ("Pages", "Chapter 1\n\nThe path began at the edge of a clearing.")
        ]
        for (index, sample) in examples.enumerated().reversed() {
            library.add(Clip(text: sample.1, source: sample.0,
                             date: Date().addingTimeInterval(-Double(index * 121 + 18)),
                             board: index == 1 ? "Reading" : (index == 5 ? "Trips" : nil)))
        }
        if let icon = NSImage(systemSymbolName: "mountain.2.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 110, weight: .regular)
                .applying(.init(paletteColors: [.systemIndigo, .systemTeal]))),
           let data = icon.tiffRepresentation {
            library.clips.insert(Clip(text: "", image: data, source: "Preview", date: Date().addingTimeInterval(-90)), at: 1)
        }
    }
}
