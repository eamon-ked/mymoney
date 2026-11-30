//
//  RedesignRecapCard.swift
//  Nokael Money
//
//  "Share my month": a calm card with the best true thing about a month, in percentages only.
//  No amounts and no currency, so it says nothing about what someone earns or spends,
//  and reads the same in every country. Shared through the person's own apps; nothing is sent by Nokael.
//

import SwiftUI
import StoreKit
import NokaelCore

extension Redesign {
    /// Where a shared card leads: a page we can update without an app release, which goes on to the App Store
    static let friendLink = URL(string: "https://money.nokael.com/friend")!

    /// The share button under a month's totals on Reports
    struct ShareMonth: View {
        let recap: MonthRecap
        let monthName: String
        /// The month just ended, shared while the page shows the month still going
        var isLastMonth = false
        @AppStorage("sharedRecap") private var sharedRecap = false

        var body: some View {
            let image = MonthRecapCard(recap: recap, monthName: monthName).image()
            ShareLink(item: image, subject: Text("My \(monthName)"), message: Text(message),
                      preview: SharePreview("My \(monthName) with Nokael Money", image: image)) {
                Label(isLastMonth ? "Share last month (\(monthName))" : "Share my \(monthName)", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(QuietButtonStyle())
            .simultaneousGesture(TapGesture().onEnded { sharedRecap = true })
            .accessibilityIdentifier("shareMonth")
            .accessibilityHint("Shares percentages only, never amounts")
        }

        private var message: String {
            String(localized: "My \(monthName) with Nokael Money. Budgeting without linking my bank: \(Redesign.friendLink.absoluteString)")
        }
    }

    /// After someone has shared a month they're happy with, ask once per version for a rating
    struct AskForRatingAfterShare: ViewModifier {
        @AppStorage("sharedRecap") private var sharedRecap = false
        @AppStorage("reviewAskedVersion") private var askedVersion = ""
        @Environment(\.requestReview) private var requestReview

        func body(content: Content) -> some View {
            content.onAppear {
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                guard sharedRecap, askedVersion != version else { return }
                askedVersion = version
                sharedRecap = false
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    requestReview()
                }
            }
        }
    }

    /// The card itself, always in light colours so it looks the same in any chat or story
    struct MonthRecapCard: View {
        let recap: MonthRecap
        let monthName: String

        private let green = Color(red: 0.204, green: 0.298, blue: 0.239)
        private let cream = Color(red: 0.965, green: 0.961, blue: 0.941)
        private let sage = Color(red: 0.659, green: 0.722, blue: 0.627)

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "leaf").font(.system(size: 20, weight: .light))
                    Text("Nokael Money").font(.system(size: 15, weight: .medium))
                    Spacer()
                    Text(monthName).font(.system(size: 14)).foregroundStyle(green.opacity(0.7))
                }
                .foregroundStyle(green)

                Spacer(minLength: 24)
                headline
                Spacer(minLength: 24)

                if !recap.shares.isEmpty {
                    Text("Where it went").font(.system(size: 13, weight: .medium)).foregroundStyle(green.opacity(0.7))
                        .padding(.bottom, 10)
                    VStack(spacing: 10) {
                        ForEach(recap.shares, id: \.name) { share in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(share.name).lineLimit(1)
                                    Spacer()
                                    Text("\(share.percent)%").monospacedDigit()
                                }
                                .font(.system(size: 14)).foregroundStyle(green)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(sage.opacity(0.3))
                                        Capsule().fill(green.opacity(0.75))
                                            .frame(width: max(6, geo.size.width * CGFloat(share.percent) / 100))
                                    }
                                }
                                .frame(height: 6)
                            }
                        }
                    }
                    Spacer(minLength: 24)
                }

                Rectangle().fill(green.opacity(0.15)).frame(height: 1)
                Text("Budgeted privately with Nokael Money · on the App Store")
                    .font(.system(size: 12)).foregroundStyle(green.opacity(0.65))
                    .padding(.top, 12)
            }
            .padding(28)
            .frame(width: 360, height: 450, alignment: .topLeading)
            .background(
                LinearGradient(colors: [cream, Color(red: 0.918, green: 0.933, blue: 0.894)], startPoint: .top, endPoint: .bottom)
            )
            .environment(\.colorScheme, .light)
            .dynamicTypeSize(.large)
        }

        @ViewBuilder private var headline: some View {
            let small = Font.system(size: 20)
            let big = Font.system(size: 52, weight: .semibold)
            VStack(alignment: .leading, spacing: 4) {
                switch recap.headline {
                case .kept(let percent):
                    Text("I kept").font(small).foregroundStyle(green.opacity(0.8))
                    Text("\(percent)%").font(big).tracking(-1).monospacedDigit().foregroundStyle(green)
                    Text("of what came in").font(small).foregroundStyle(green.opacity(0.8))
                case .spentLess(let percent):
                    Text("I spent").font(small).foregroundStyle(green.opacity(0.8))
                    Text("\(percent)% less").font(big).tracking(-1).monospacedDigit().foregroundStyle(green)
                    Text("than the month before").font(small).foregroundStyle(green.opacity(0.8))
                case .onBudget(let within, let planned):
                    Text("On budget in").font(small).foregroundStyle(green.opacity(0.8))
                    Text("\(within) of \(planned)").font(big).tracking(-1).monospacedDigit().foregroundStyle(green)
                    Text("planned categories").font(small).foregroundStyle(green.opacity(0.8))
                case .atAGlance:
                    Text("My month").font(small).foregroundStyle(green.opacity(0.8))
                    Text("at a glance").font(.system(size: 40, weight: .semibold)).tracking(-1).foregroundStyle(green)
                }
            }
            .minimumScaleFactor(0.6).lineLimit(1)
        }

        /// A sharp picture of the card to share
        @MainActor func image() -> Image {
            let renderer = ImageRenderer(content: self)
            renderer.scale = 3
            return renderer.uiImage.map { Image(uiImage: $0) } ?? Image(systemName: "leaf")
        }
    }
}
