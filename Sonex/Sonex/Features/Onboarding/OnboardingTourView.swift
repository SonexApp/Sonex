//
//  OnboardingTourView.swift
//  Sonex
//
//  SNX-96: the short tour each tab shows on its first visit: 2–3 swipeable
//  cards with a mock of the screen, Skip, and Next / Done. Supersedes the
//  content half of SNX-52.
//

import SwiftUI
import SonexShared

struct OnboardingCard: Identifiable {
    let title: String
    let text: String
    let mock: OnboardingMock
    var id: String { title }

    static func cards(for tab: SonexTab) -> [OnboardingCard] {
        switch tab {
        case .scan:
            return [
                OnboardingCard(title: "Add your records",
                               text: "Search by title or artist, scan the barcode, or photograph the cover. Pick the right pressing, grade it, and it's saved to your crates.",
                               mock: .addRecord),
                OnboardingCard(title: "Spin Tags",
                               text: "Stick a Spin Tag on a sleeve and link it to the record. After that, hold your iPhone near the tag to open the record, even when Sonex is closed.",
                               mock: .spinTag),
            ]
        case .collection:
            return [
                OnboardingCard(title: "Your crates",
                               text: "Your records live in crates. Make as many as you like and sort them your way: by genre, by mood, or by the shelf they sit on.",
                               mock: .crates),
                OnboardingCard(title: "Stack, Scatter, Spines",
                               text: "Open a crate to flip through it. Stack shows one cover at a time, Scatter spreads them out to push around, and Spines lines them up like a shelf: scroll forever, tilt your phone to peek at the covers, tap one to open it.",
                               mock: .crateViews),
                OnboardingCard(title: "For Sale and Wishlist",
                               text: "Put a record in For Sale to take offers on it. Add the records you're hunting for to Wishlist, so sellers who have them can make you an offer.",
                               mock: .saleAndWishlist),
            ]
        case .discover:
            return [
                OnboardingCard(title: "The map",
                               text: "Discover shows what's happening near you. Tap a pin for the details, and RSVP to the ones you'll go to.",
                               mock: .map),
                OnboardingCard(title: "Post types",
                               text: "Each color is a kind of post. Record stores and listening spaces are always there; crate drops, swaps, sales, DJ sets and events come and go. Post your own from the map.",
                               mock: .postTypes),
                OnboardingCard(title: "Radius and Following",
                               text: "Use the radius chips to look closer to home or farther out. Turn on Following to see only posts from people you follow.",
                               mock: .filters),
            ]
        case .exchange:
            return [
                OnboardingCard(title: "Offers and counters",
                               text: "Make an offer on a record that's for sale: cash, a swap, or both. The seller can accept, decline or counter, and each exchange shows whose turn it is.",
                               mock: .offers),
                OnboardingCard(title: "Quick Swap",
                               text: "Already together? The seller scans your My Code and picks the records. You see everything and confirm before anything happens.",
                               mock: .quickSwap),
                OnboardingCard(title: "Complete in person",
                               text: "Meet up, check the record and settle up in person. Once the record is in your hands, mark the exchange complete and it moves into your crates.",
                               mock: .complete),
            ]
        case .profile:
            return [
                OnboardingCard(title: "Your profile",
                               text: "Your photo, bio and stats. Your Discover posts and RSVPs show here too; tap one to open it.",
                               mock: .profile),
                OnboardingCard(title: "My Code",
                               text: "Tap the QR button to show your code. A seller scans it to start a Quick Swap with you.",
                               mock: .myCode),
                OnboardingCard(title: "Wishlist offers and Business claims",
                               text: "Sellers who have a record on your Wishlist can send you an offer. Run a record store or venue? A Business profile can claim its Discover listing, and the Sonex team reviews each claim.",
                               mock: .wishlistAndClaims),
            ]
        }
    }
}

struct OnboardingTourView: View {
    let tab: SonexTab
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    private var cards: [OnboardingCard] { OnboardingCard.cards(for: tab) }
    private var isLast: Bool { page >= cards.count - 1 }

    var body: some View {
        ZStack {
            SonexBackdrop()
            VStack(spacing: 0) {
                HStack {
                    Label("\(tab.label) tips", systemImage: tab.icon)
                        .font(.headline)
                        .foregroundStyle(Color.sonexMilk)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Skip", action: onFinish)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.sonexMilk.opacity(0.85))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityHint("Closes the tips for this tab")
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                TabView(selection: $page) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        cardView(card, index: index).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))

                Button {
                    if isLast {
                        onFinish()
                    } else if reduceMotion {
                        page += 1
                    } else {
                        withAnimation(.easeInOut(duration: 0.3)) { page += 1 }
                    }
                } label: {
                    Text(isLast ? "Done" : "Next")
                        .font(.headline)
                        .foregroundStyle(Color.sonexEspresso)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.sonexAccent, in: RoundedRectangle(cornerRadius: 14))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
    }

    private func cardView(_ card: OnboardingCard, index: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                OnboardingMockView(mock: card.mock)
                Text(card.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Color.sonexMilk)
                    .accessibilityAddTraits(.isHeader)
                Text(card.text)
                    .font(.body)
                    .foregroundStyle(Color.sonexMilk.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 48) // room for the page dots
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue("Tip \(index + 1) of \(cards.count)")
    }
}
