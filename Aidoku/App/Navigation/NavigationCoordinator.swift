//
//  NavigationCoordinator.swift
//  Aidoku
//
//  Created by Skitty on 4/28/25.
//

import SwiftUI

#if os(macOS)
/// A pushed/presented screen on macOS. Wraps the view in `AnyView` so arbitrary
/// shared SwiftUI views can be pushed exactly like on iOS.
struct NavigationDestination: Identifiable, Hashable {
    let id = UUID()
    let title: String?
    let view: AnyView

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// macOS: drives a SwiftUI `NavigationStack` path (see `CoordinatedNavigationStack`)
/// instead of a `UINavigationController`. API mirrors the iOS coordinator.
@MainActor
class NavigationCoordinator: ObservableObject {
    @Published var path: [NavigationDestination] = []
    @Published var sheet: NavigationDestination?

    weak var rootViewController: NSViewController?

    init(rootViewController: NSViewController? = nil) {
        self.rootViewController = rootViewController
    }

    func push<V: View>(_ view: V, animated: Bool = true, title: String? = nil) {
        let destination = NavigationDestination(
            title: title,
            view: AnyView(view.environmentObject(self))
        )
        if animated {
            path.append(destination)
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                path.append(destination)
            }
        }
    }

    /// Presents a view as a sheet over the current navigation stack.
    func present<V: View>(_ view: V, animated: Bool = true) {
        sheet = NavigationDestination(title: nil, view: AnyView(view))
    }

    func present(_ viewController: NSViewController, animated: Bool = true) {
        if let safari = viewController as? SFSafariViewController {
            NSWorkspace.shared.open(safari.url)
            return
        }
        if let alert = viewController as? UIAlertController {
            alert.show()
            return
        }
        (rootViewController ?? UIApplication.shared.appDelegate?.topViewController)?
            .present(viewController, animated: animated)
    }

    func pop(animated: Bool = true) {
        if !path.isEmpty {
            path.removeLast()
        }
    }

    /// The coordinator that presented this one in a sheet (see `presentStack`).
    weak var parent: NavigationCoordinator?

    func dismiss(animated: Bool = true) {
        if sheet != nil {
            sheet = nil
        } else if let parent {
            // like iOS dismissing a presented navigation controller: close the whole modal
            parent.sheet = nil
        } else {
            pop(animated: animated)
        }
    }

    /// Presents `view` in a sheet with its own navigation stack (the macOS counterpart of
    /// presenting a `SwiftUINavigationViewController`), so pushes stay inside the sheet.
    func presentStack<V: View>(_ view: V, minWidth: CGFloat = 520, minHeight: CGFloat = 480) {
        let child = NavigationCoordinator(rootViewController: rootViewController)
        child.parent = self
        present(
            CoordinatedNavigationStack(coordinator: child) {
                view
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(NSLocalizedString("CANCEL")) { child.dismiss() }
                        }
                    }
            }
            .frame(minWidth: minWidth, minHeight: minHeight)
        )
    }
}

/// Optional handle to the enclosing stack's coordinator, for views that can't require
/// the environment object (e.g. shared setting rows that also appear outside a stack).
extension EnvironmentValues {
    @Entry var macNavigationCoordinator: NavigationCoordinator?
}

/// A `NavigationStack` bound to a macOS `NavigationCoordinator`.
struct CoordinatedNavigationStack<Root: View>: View {
    @ObservedObject var coordinator: NavigationCoordinator
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            root()
                .navigationDestination(for: NavigationDestination.self) { destination in
                    // only override the title when the pusher supplied one
                    destination.view
                        .if(destination.title != nil) { $0.navigationTitle(destination.title ?? "") }
                }
        }
        .environmentObject(coordinator)
        .environment(\.macNavigationCoordinator, coordinator)
        .sheet(item: $coordinator.sheet) { destination in
            destination.view
                .environmentObject(coordinator)
                .frame(minWidth: 420, minHeight: 360)
        }
    }
}
#else
@MainActor
class NavigationCoordinator: ObservableObject {
    weak var rootViewController: UIViewController?

    var navigationController: UINavigationController? {
        if let rootViewController = rootViewController as? UINavigationController {
            rootViewController
        } else {
            rootViewController?.navigationController
        }
    }

    init(rootViewController: UIViewController?) {
        self.rootViewController = rootViewController
    }

    func push<V: View>(_ view: V, animated: Bool = true, title: String? = nil) {
        let vc = UIHostingController(rootView: view.environmentObject(self))
        vc.title = title
        navigationController?.pushViewController(vc, animated: animated)
    }

    func push(_ viewController: UIViewController, animated: Bool = true) {
        navigationController?.pushViewController(viewController, animated: animated)
    }

//    func present<V: View>(_ view: V, animated: Bool = true) {
//        let vc = UIHostingController(rootView: view.environmentObject(self))
//        rootViewController?.present(vc, animated: animated)
//    }

    func present(_ viewController: UIViewController, animated: Bool = true) {
        rootViewController?.present(viewController, animated: animated)
    }

//    func pop(animated: Bool = true) {
//        rootViewController?.navigationController?.popViewController(animated: animated)
//    }

    func dismiss(animated: Bool = true) {
        rootViewController?.dismiss(animated: animated)
    }
}
#endif
