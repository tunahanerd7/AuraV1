import SwiftUI

// MARK: - ALTTAN AÇILAN SAYFALAR: hepsinde aynı düzen
// Üstte kaydırma çizgisi (aşağı kaydırınca kapanır) + sağ üstte sabit ✕.
// Sayfanın kendi kapat / geri butonu yerine bu kullanılır.

private struct NoctInSheetKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Alttan açılan bir sayfanın içinde miyiz (kendi ✕ butonunu göstermesin)
    var noctInSheet: Bool {
        get { self[NoctInSheetKey.self] }
        set { self[NoctInSheetKey.self] = newValue }
    }
}

/// Sağ üstteki ✕
struct NoctCloseX: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .accessibilityLabel(Text("Close"))
    }
}

/// Alttan açılan her sayfanın kökü
struct NoctSheetWrap<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .environment(\.noctInSheet, true)
            .overlay(alignment: .topTrailing) {
                NoctCloseX { dismiss() }
                    .padding(.top, 10).padding(.trailing, 10)
            }
            .presentationDragIndicator(.visible)
    }
}

/// Ayarlar gibi listelerde: sayfayı yana itmek yerine alttan açar (kaydırma çizgisi + sağ üstte ✕)
struct NoctSheetLink<Destination: View, Label: View>: View {
    @ViewBuilder var destination: () -> Destination
    @ViewBuilder var label: () -> Label
    @State private var open = false
    var body: some View {
        Button(action: { open = true }) { label() }
            .buttonStyle(.plain)
            .sheet(isPresented: $open) { NoctSheetWrap { NavigationStack { destination() } } }
    }
}
