//
//  DesignSystemViewModifiers.swift
//  Sonex Design System
//
//  Shared SwiftUI view modifiers and View extensions used throughout the app.
//  Add any universally-applicable modifier here so it stays in one place.
//

import SwiftUI
import Combine

// MARK: - Floating Keyboard Dismiss Button

/// Tracks keyboard visibility and the keyboard's current height so a floating
/// dismiss button can be positioned just above it.
@MainActor
private final class KeyboardObserver: ObservableObject {

    @Published var isVisible: Bool = false
    @Published var keyboardHeight: CGFloat = 0

    private var cancellables = Set<AnyCancellable>()

    init() {
        let willShow = NotificationCenter.default
            .publisher(for: UIResponder.keyboardWillShowNotification)

        let willHide = NotificationCenter.default
            .publisher(for: UIResponder.keyboardWillHideNotification)

        willShow
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self else { return }
                let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey]
                    as? CGRect ?? .zero
                self.keyboardHeight = frame.height
                withAnimation(Self.animation(from: notification)) {
                    self.isVisible = true
                }
            }
            .store(in: &cancellables)

        willHide
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self else { return }
                withAnimation(Self.animation(from: notification)) {
                    self.isVisible = false
                }
                // Reset height after the animation completes so the button
                // doesn't jump when the next keyboard type has a different height.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self.keyboardHeight = 0
                }
            }
            .store(in: &cancellables)
    }

    /// Mirrors the keyboard's own UIKit animation curve so the button tracks it
    /// perfectly — even when the curve is the non-standard `UIView.AnimationCurve(7)`.
    private static func animation(from notification: Notification) -> Animation {
        let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey]
            as? Double ?? 0.25
        let curveRaw = notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey]
            as? UInt ?? 0
        let options = UIView.AnimationOptions(rawValue: curveRaw << 16)

        // Map UIKit options to a SwiftUI animation that feels identical.
        if options.contains(.curveEaseInOut) {
            return .easeInOut(duration: duration)
        } else if options.contains(.curveEaseIn) {
            return .easeIn(duration: duration)
        } else if options.contains(.curveEaseOut) {
            return .easeOut(duration: duration)
        } else {
            // Default: keyboard uses a custom spring — a quick linear is a
            // reasonable stand-in at the keyboard's native duration.
            return .linear(duration: duration)
        }
    }
}

// MARK: - Floating Dismiss Button View

private struct FloatingKeyboardDismissButton: View {

    @StateObject private var keyboard = KeyboardObserver()

    var body: some View {
        GeometryReader { proxy in
            Group {
                if keyboard.isVisible {
                    dismissButton
                        // Sit just above the keyboard (+ a small breathing room gap).
                        .padding(.bottom, keyboard.keyboardHeight + 12)
                        .transition(
                            .asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity),
                                removal: .move(edge: .bottom).combined(with: .opacity)
                            )
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            // Ignore safe areas so the height calculation is in screen coordinates,
            // matching the keyboard frame reported by UIKit.
            .ignoresSafeArea()
        }
    }

    private var dismissButton: some View {
        Button(action: dismissKeyboard) {
            Image(systemName: "chevron.down")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.sonexAccent)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(Color.sonexMilk.opacity(0.12), lineWidth: 0.5)
                }
                // Subtle upward shadow so the pill reads against any background.
                .shadow(color: .black.opacity(0.35), radius: 8, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss keyboard")
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil
        )
    }
}

// MARK: - App-Level Modifier

/// Wraps any root view in a `ZStack` that places the floating dismiss button
/// above all content. Attach this **once** at the top of the view hierarchy
/// (e.g. `RootView` or `WindowGroup`) so every screen in the app benefits
/// automatically — album scanning, profile editing, post creation, chat, etc.
private struct FloatingKeyboardDismissModifier: ViewModifier {
    func body(content: Content) -> some View {
        ZStack {
            content
            FloatingKeyboardDismissButton()
                // Interactions pass through to the content everywhere except
                // the button itself, which has its own hit-test area.
                .allowsHitTesting(true)
        }
    }
}

// MARK: - Public View Extensions

public extension View {

    /// Adds the floating keyboard-dismiss arrow that appears above the keyboard
    /// for every screen in the app. Call this **once** on your root view.
    ///
    /// ```swift
    /// // In SonexApp.swift:
    /// RootView()
    ///     .floatingKeyboardDismiss()
    /// ```
    func floatingKeyboardDismiss() -> some View {
        modifier(FloatingKeyboardDismissModifier())
    }
}

// MARK: - Sonex Text Field Style

/// Applies the standard Sonex input-field visual treatment:
/// dark surface background, white text, and rounded corners.
///
/// Usage:
/// ```swift
/// TextField("Username", text: $username)
///     .sonexFieldStyle()
/// ```
public extension View {
    func sonexFieldStyle() -> some View {
        self
            .padding(14)
            .background(Color.sonexSurface)
            .foregroundStyle(Color.sonexMilk)
            .tint(Color.sonexAccent)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.sonexMilk.opacity(0.08), lineWidth: 0.5)
            }
    }
}

// MARK: - Error alert (REQ-18 / SNX-21)

/// The one way Sonex shows a failed action: a plain alert with the error's
/// message. Bind it to an optional message; setting it shows the alert and
/// dismissing clears it.
///
///     @State private var errorMessage: String?
///     …
///     .errorAlert($errorMessage)
///     …
///     catch { errorMessage = error.localizedDescription }
public extension View {
    func errorAlert(_ message: Binding<String?>, title: String = "Something went wrong") -> some View {
        alert(title, isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
