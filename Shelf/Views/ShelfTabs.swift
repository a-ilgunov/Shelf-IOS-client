import Combine
import SwiftUI
import UIKit

enum ShelfTab: String, CaseIterable {
    case catalog = "Лента", search = "Поиск", messages = "Сообщения", profile = "Профиль"

    var icon: String {
        switch self {
        case .catalog: "TabFeed"
        case .search: "TabSearch"
        case .messages: "TabMessages"
        case .profile: "TabProfile"
        }
    }
}

struct ShelfTabs: View {
    @StateObject private var app: AppModel

    init(app: AppModel) {
        _app = StateObject(wrappedValue: app)
    }

    var body: some View {
        // Each page handles the keyboard itself; the tab bar stays at the bottom under the keyboard.
        ShelfTabController(app: app)
            .ignoresSafeArea()
    }
}

private struct ShelfTabController: UIViewControllerRepresentable {
    let app: AppModel

    final class Coordinator {
        var flows: [ShelfTab: ShelfFlow] = [:]
        var sessionObserver: AnyCancellable?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UITabBarController {
        let tabs = UITabBarController()
        tabs.overrideUserInterfaceStyle = .light
        tabs.view.tintColor = UIColor(Palette.accent)
        tabs.viewControllers = ShelfTab.allCases.map { tab in
            let controller: UIViewController
            if tab == .messages {
                let placeholder = Text("Экран сообщений")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.paper.ignoresSafeArea())
                controller = UIHostingController(rootView: placeholder)
            } else {
                let nav = UINavigationController()
                nav.view.backgroundColor = UIColor(ProfileColor.background)
                let flow = ShelfFlow(app: app, tab: tab)
                flow.attach(nav)
                context.coordinator.flows[tab] = flow
                controller = nav
            }
            let item = UITabBarItem(title: tab.rawValue, image: UIImage(named: tab.icon)?.withRenderingMode(.alwaysTemplate), tag: 0)
            item.accessibilityIdentifier = "tab." + tab.icon
            controller.tabBarItem = item
            return controller
        }
        // #18383, 1.1: the feed is the main page.
        tabs.selectedIndex = ShelfTab.allCases.firstIndex(of: .catalog) ?? 0
        let flows = context.coordinator.flows
        context.coordinator.sessionObserver = app.session.$session
            .map(\.?.userID).removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { flows[.profile]?.sessionChanged() } }
        ShelfFlow.linkHandler = { [weak tabs] url in
            if url.host == "mail" { flows[.profile]?.openMailLink(url); return }
            // Direct links open in the visible tab: shelf://object/{id}, shelf://collection/{id}, shelf://user/{id},
            // shelf://community/{id}, shelf://post/{id}.
            let parts = url.pathComponents.filter { $0 != "/" }
            guard let id = parts.first else { return }
            let page: ShelfPage
            switch url.host {
            case "object": page = .object(id: id)
            case "collection": page = .collection(id: id)
            case "user": page = .guestProfile(id: id)
            case "community": page = .community(id: id)
            case "post": page = .post(id: id)
            default: return
            }
            let index = tabs?.selectedIndex ?? 0
            let tab = ShelfTab.allCases.indices.contains(index) ? ShelfTab.allCases[index] : .catalog
            if let flow = flows[tab] { flow.show(page) } else { tabs?.selectedIndex = 0; flows[.catalog]?.show(page) }
        }
        return tabs
    }

    func updateUIViewController(_ controller: UITabBarController, context: Context) {}
}

enum ShelfPage: Equatable {
    case login, register, recover, changePassword, faq, resend, mailSent, sendError, verified, expired, profile
    case guestProfile(id: String)
    case friends(userID: String, isOwner: Bool)
    case blockedUsers
    case communities(userID: String, isOwner: Bool)
    case collections(userID: String, isOwner: Bool)
    case catalog
    case object(id: String)
    case rate(objectID: String)
    case collection(id: String)
    /// When `objectID` is set the object is added to the new collection right after it is created.
    case createCollection(objectID: String?)
    case editCollection(id: String)
    case collectionAccess(id: String)
    case addObjects(collectionID: String)
    case search
    case searchCommunities
    case feed
    case community(id: String)
    case createCommunity
    case manageCommunity(id: String)
    case post(id: String)
    case createPost(communityID: String, communityName: String)
    case suggestObject
    case mySubmissions
    case submission(id: String)
    case adminPanel
    case adminSubmission(id: String)

    /// Name of the page in the back link of the next page.
    var backTitle: String {
        switch self {
        case .catalog: "Каталог"
        case .search, .searchCommunities: "Поиск"
        case .object, .rate: "Об объекте"
        case .collection: "К коллекции"
        case .collections: "Коллекции"
        case .profile, .guestProfile: "Профиль"
        case .friends: "Друзья"
        case .blockedUsers: "Заблокированные"
        case .communities: "Сообщества"
        case .feed: "Лента"
        case .community, .manageCommunity: "К сообществу"
        case .post: "К публикации"
        case .mySubmissions: "Мои заявки"
        case .adminPanel: "Заявки"
        case .adminSubmission(let id): "Заявка № " + id
        case .faq: "FAQ"
        default: "Назад"
        }
    }

    var showsTabBar: Bool {
        switch self {
        case .recover, .changePassword, .faq, .resend, .mailSent, .sendError, .verified, .expired: false
        default: true
        }
    }

    var isSignIn: Bool { self == .login || self == .register }
}

/// Navigation inside one tab. Pages are SwiftUI views hosted in a UINavigationController with a hidden
/// bar, so every page draws its own back link as in the mockups.
@MainActor
final class ShelfFlow: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    static var linkHandler: ((URL) -> Void)?

    let app: AppModel
    let tab: ShelfTab
    private weak var navigation: UINavigationController?
    private var pendingLink: ShelfPage?
    private var pages: [ObjectIdentifier: ShelfPage] = [:]

    var profiles: any ProfileService { app.profiles }
    var ownerID: String? { app.userID }

    init(app: AppModel, tab: ShelfTab) {
        self.app = app
        self.tab = tab
        super.init()
    }

    func attach(_ nav: UINavigationController) {
        navigation = nav
        nav.setNavigationBarHidden(true, animated: false)
        nav.interactivePopGestureRecognizer?.delegate = self
        nav.setViewControllers([controller(rootPage)], animated: false)
        if let pendingLink {
            self.pendingLink = nil
            show(pendingLink, animated: false)
        }
    }

    private var rootPage: ShelfPage {
        switch tab {
        case .catalog: .feed
        case .search: .search
        default: app.isSignedIn ? .profile : .login
        }
    }

    /// Title of the page under the current one, for its back link.
    func previousTitle(before page: ShelfPage) -> String? {
        guard let stack = navigation?.viewControllers,
              let index = stack.lastIndex(where: { pages[ObjectIdentifier($0)] == page }), index > 0 else { return nil }
        return pages[ObjectIdentifier(stack[index - 1])]?.backTitle
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let navigation else { return false }
        return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
    }

    func show(_ page: ShelfPage, animated: Bool = true) {
        navigation?.view.endEditing(true)
        navigation?.pushViewController(controller(page), animated: animated)
    }

    /// Replaces the current page, e.g. a creation form with the created collection.
    func replace(with page: ShelfPage) {
        guard let navigation else { return }
        var stack = navigation.viewControllers
        stack.removeLast()
        stack.append(controller(page))
        navigation.setViewControllers(stack, animated: true)
    }

    func back() { navigation?.popViewController(animated: true) }

    /// Returns to the nearest page of the given kind, or one step back.
    func back(to predicate: (ShelfPage) -> Bool) {
        guard let navigation else { return }
        if let target = navigation.viewControllers.dropLast().last(where: { pages[ObjectIdentifier($0)].map(predicate) ?? false }) {
            navigation.popToViewController(target, animated: true)
        } else {
            navigation.popViewController(animated: true)
        }
    }

    func openProfile(id: String) {
        if id == ownerID, tab == .profile {
            navigation?.popToRootViewController(animated: true)
        } else {
            show(id == ownerID ? .profile : .guestProfile(id: id))
        }
    }

    /// Profile tab: back to the sign-in root. Other tabs show sign-in on top of the current page.
    func login() {
        guard let navigation else { return }
        if tab != .profile {
            if let index = navigation.viewControllers.firstIndex(where: { pages[ObjectIdentifier($0)]?.isSignIn == true }) {
                navigation.popToViewController(navigation.viewControllers[index], animated: true)
            } else {
                show(.login)
            }
            return
        }
        if pages[ObjectIdentifier(navigation.viewControllers.first!)] == .login {
            navigation.popToRootViewController(animated: true)
        } else {
            navigation.setViewControllers([controller(.login)], animated: true)
        }
    }

    /// An action needs an account: show sign-in, then return here without performing the action.
    func requireLogin() { show(.login) }

    func didSignIn() {
        navigation?.view.endEditing(true)
        guard let navigation else { return }
        if tab == .profile {
            navigation.setViewControllers([controller(.profile)], animated: false)
            selectTab(.catalog)
        } else if let index = navigation.viewControllers.firstIndex(where: { pages[ObjectIdentifier($0)]?.isSignIn == true }), index > 0 {
            navigation.popToViewController(navigation.viewControllers[index - 1], animated: true)
        }
    }

    func signOut() {
        Task {
            await app.auth.logout()
            login()
        }
    }

    func sessionChanged() {
        guard tab == .profile, let navigation else { return }
        let root = pages[ObjectIdentifier(navigation.viewControllers.first!)]
        if app.isSignedIn, root == .login, navigation.viewControllers.count == 1 {
            navigation.setViewControllers([controller(.profile)], animated: false)
        } else if !app.isSignedIn, root != .login {
            navigation.setViewControllers([controller(.login)], animated: false)
        }
    }

    func selectTab(_ tab: ShelfTab) {
        guard let tabs = navigation?.tabBarController,
              let index = ShelfTab.allCases.firstIndex(of: tab) else { return }
        tabs.selectedIndex = index
    }

    func sendMail(to address: String, recovery: Bool = false) {
        let email = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = email.isEmpty || email.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s]+$"#, options: .regularExpression) != nil
        show(valid ? (recovery ? .changePassword : .mailSent) : .sendError)
    }

    func openMailLink(_ url: URL) {
        guard url.scheme == "shelf", url.host == "mail" else { return }
        let page: ShelfPage
        switch url.path {
        case "/verified": page = .verified
        case "/expired": page = .expired
        case "/reset": page = .changePassword
        default: return
        }
        if let navigation { navigation.tabBarController?.selectedViewController = navigation }
        if navigation == nil { pendingLink = page } else { show(page) }
    }

    private func controller(_ page: ShelfPage) -> UIViewController {
        let fromFAQ = navigation.flatMap { $0.topViewController.map { pages[ObjectIdentifier($0)] == .faq } } ?? false
        let host = UIHostingController(rootView: ShelfPageView(page: page, flow: self, app: app, fromFAQ: fromFAQ))
        host.hidesBottomBarWhenPushed = !page.showsTabBar
        host.view.backgroundColor = UIColor(ProfileColor.background)
        host.overrideUserInterfaceStyle = .light
        host.restorationIdentifier = String(describing: page)
        pages[ObjectIdentifier(host)] = page
        return host
    }
}

private struct ShelfPageView: View {
    let page: ShelfPage
    let flow: ShelfFlow
    @ObservedObject var app: AppModel
    let fromFAQ: Bool

    var body: some View {
        Group {
            switch page {
            case .login, .register: AuthView(registering: page == .register, flow: flow)
            case .recover, .changePassword, .resend, .faq: HelpView(page: page, flow: flow, fromFAQ: fromFAQ)
            case .mailSent, .sendError, .verified, .expired: MailView(page: page, flow: flow)
            case .profile: ProfilePage(flow: flow)
            case .friends(let id, let isOwner): FriendsView(userID: id, isOwner: isOwner, flow: flow)
            case .blockedUsers: BlockedUsersView(flow: flow)
            case .collections(let id, let isOwner): CollectionsView(userID: id, isOwner: isOwner, flow: flow)
            case .communities(let id, let isOwner): CommunitiesView(userID: id, isOwner: isOwner, flow: flow)
            case .guestProfile(let id): ProfilePage(userID: id, flow: flow)
            case .catalog: CatalogView(flow: flow, backTitle: flow.previousTitle(before: page))
            case .object(let id): ObjectView(objectID: id, flow: flow)
            case .rate(let id): RatingView(objectID: id, flow: flow)
            case .collection(let id): CollectionView(collectionID: id, flow: flow)
            case .createCollection(let objectID): CollectionFormView(mode: .create(addingObject: objectID), flow: flow)
            case .editCollection(let id): CollectionFormView(mode: .edit(id), flow: flow)
            case .collectionAccess(let id): CollectionAccessView(collectionID: id, flow: flow)
            case .addObjects(let id): AddObjectsView(collectionID: id, flow: flow)
            case .search: SearchView(flow: flow)
            case .searchCommunities: SearchView(flow: flow, communities: true)
            case .feed: FeedView(flow: flow)
            case .community(let id): CommunityView(communityID: id, flow: flow)
            case .createCommunity: CommunityFormView(communityID: nil, flow: flow)
            case .manageCommunity(let id): CommunityFormView(communityID: id, flow: flow)
            case .post(let id): PostView(postID: id, flow: flow)
            case .createPost(let id, let name): PostFormView(communityID: id, communityName: name, flow: flow)
            case .suggestObject: SuggestObjectView(flow: flow)
            case .mySubmissions: MySubmissionsView(flow: flow)
            case .submission(let id): SubmissionView(submissionID: id, flow: flow)
            case .adminPanel: AdminPanelView(flow: flow)
            case .adminSubmission(let id): AdminSubmissionView(submissionID: id, flow: flow)
            }
        }
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .background(ProfileColor.background.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let notice = app.notice {
                NoticeBanner(notice: notice).padding(.horizontal, 20).padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: app.notice)
    }
}
