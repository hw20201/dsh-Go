import Foundation
import UIKit

struct IOSNativeToolRequest: Decodable {
  struct Owner: Decodable { let sessionId: String; let callId: String }
  struct Action: Decodable {
    let kind: String
    let url: String?
    let text: String?
    let ref: String?
    let epoch: Int?
    let key: String?
    let direction: String?
    let maxBytes: Int?
    let params: String?
  }
  let v: Int
  let runId: String
  let id: String
  let owner: Owner
  let action: Action
  let expiresAt: Double
}
struct IOSNativeToolOutcome {
  let text: String
  let isError: Bool
  /// A JPEG, for a tool whose answer is a picture.
  var image: Data?
  static func failure(_ text: String) -> Self { Self(text: text, isError: true) }
  static func success(_ text: String) -> Self { Self(text: text, isError: false) }
}

@MainActor
final class IOSNativeToolApproval: UIViewController, UIScrollViewDelegate {
  private let heading: String
  private let detail: String
  private let allowTitle: String
  private let denyTitle: String
  private let answer: (Bool) -> Void
  private let preview: Data?
  private let notifications: NotificationCenter
  private let mayReveal: @MainActor () -> Bool
  private var contentStack: UIStackView?
  private var headingView: UILabel?
  private var detailView: UITextView?
  private var previewImageView: UIImageView?
  private var decodedPreview: UIImage?
  private var contentVisible = false
  private var lifecycleAllowsContent = true
  init(heading: String = "允许这一次系统工具操作？", detail: String, allow: String = "允许一次", deny: String = "拒绝",
       preview: Data? = nil, notifications: NotificationCenter = .default,
       mayReveal: (@MainActor () -> Bool)? = nil, answer: @escaping (Bool) -> Void) {
    self.heading = heading; self.detail = detail; self.allowTitle = allow; self.denyTitle = deny; self.answer = answer
    self.preview = preview
    self.notifications = notifications
    self.mayReveal = mayReveal ?? {
      UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
    }
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .pageSheet
    isModalInPresentation = true
    // Selector notifications run synchronously on UIKit's lifecycle thread.
    // Do not enqueue a Task/main.async: the app-switcher snapshot may follow
    // immediately after the lifecycle callback returns.
    for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification,
                 UIApplication.protectedDataWillBecomeUnavailableNotification] {
      notifications.addObserver(self, selector: #selector(redactContent(_:)), name: name, object: nil)
    }
    for name in [UIApplication.didBecomeActiveNotification, UIApplication.protectedDataDidBecomeAvailableNotification] {
      notifications.addObserver(self, selector: #selector(restoreContentIfActive(_:)), name: name, object: nil)
    }
    for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification] {
      notifications.addObserver(self, selector: #selector(redactSceneContent(_:)), name: name, object: nil)
    }
    notifications.addObserver(self, selector: #selector(restoreSceneContentIfActive(_:)),
      name: UIScene.didActivateNotification, object: nil)
    // On iOS 9+, selector registration does not require manual removal after
    // deallocation: NotificationCenter cleans stale entries on later delivery.
    // There is no observer block retaining this controller (iOS 15+ target).
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let title = UILabel()
    title.text = heading
    title.numberOfLines = 0
    title.font = .preferredFont(forTextStyle: .headline)
    headingView = title
    let text = UITextView()
    text.isEditable = false
    text.isSelectable = true
    text.text = detail
    text.font = .preferredFont(forTextStyle: .body)
    detailView = text
    let deny = UIButton(type: .system)
    deny.setTitle(denyTitle, for: .normal)
    deny.addAction(UIAction { [weak self] _ in self?.choose(false) }, for: .touchUpInside)
    let allow = UIButton(type: .system)
    allow.setTitle(allowTitle, for: .normal)
    allow.addAction(UIAction { [weak self] _ in self?.choose(true) }, for: .touchUpInside)
    let buttons = UIStackView(arrangedSubviews: [deny, allow])
    buttons.distribution = .fillEqually
    var rows: [UIView] = [title]
    if let preview, preview.count <= 880 * 1024, let image = UIImage(data: preview) {
      let zoom = UIScrollView()
      let picture = UIImageView(image: image)
      picture.contentMode = .scaleAspectFit
      picture.frame = CGRect(x: 0, y: 0, width: max(1, view.bounds.width - 40), height: 220)
      zoom.addSubview(picture); zoom.contentSize = picture.bounds.size
      zoom.minimumZoomScale = 1; zoom.maximumZoomScale = 8; zoom.delegate = self
      zoom.heightAnchor.constraint(equalToConstant: 220).isActive = true
      zoom.accessibilityLabel = "上次观察的标号截图，可缩放核对；不是实时画面"
      decodedPreview = image
      previewImageView = picture; rows.append(zoom)
    }
    rows += [text, buttons]
    let stack = UIStackView(arrangedSubviews: rows)
    stack.axis = .vertical; stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    contentStack = stack
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
      stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
      stack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
      buttons.heightAnchor.constraint(equalToConstant: 48),
    ])
    refreshVisibility()
  }
  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    refreshVisibility()
  }
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    refreshVisibility()
  }
  private var mayShowContentNow: Bool {
    guard mayReveal() else { return false }
    if let scene = viewIfLoaded?.window?.windowScene {
      return scene.activationState == .foregroundActive
    }
    return true
  }
  private func refreshVisibility() { setContentVisible(lifecycleAllowsContent && mayShowContentNow) }
  private func setContentVisible(_ visible: Bool) {
    contentVisible = visible
    guard isViewLoaded else { return }
    UIView.performWithoutAnimation {
      if !visible { view.endEditing(true) }
      contentStack?.isHidden = !visible
      view.accessibilityElementsHidden = !visible
      view.isUserInteractionEnabled = visible
      // Remove sensitive content from the displayed views as well as hiding
      // their common container. The original approved values remain private
      // in this controller for return to the same sheet; this is not erasure.
      headingView?.text = visible ? heading : nil
      detailView?.isSelectable = visible
      detailView?.text = visible ? detail : nil
      previewImageView?.image = visible ? decodedPreview : nil
    }
  }
  private func choose(_ allowed: Bool) {
    guard contentVisible, mayShowContentNow else { setContentVisible(false); return }
    answer(allowed)
  }
  @objc private func redactContent(_ notification: Notification) {
    lifecycleAllowsContent = false
    setContentVisible(false)
  }
  @objc private func restoreContentIfActive(_ notification: Notification) {
    if mayShowContentNow { lifecycleAllowsContent = true }
    refreshVisibility()
  }
  private func concernsThisScene(_ notification: Notification) -> Bool {
    guard let ownScene = viewIfLoaded?.window?.windowScene else { return true }
    return (notification.object as? UIScene) === ownScene
  }
  @objc private func redactSceneContent(_ notification: Notification) {
    guard concernsThisScene(notification) else { return }
    redactContent(notification)
  }
  @objc private func restoreSceneContentIfActive(_ notification: Notification) {
    guard concernsThisScene(notification) else { return }
    restoreContentIfActive(notification)
  }
  func viewForZooming(in scrollView: UIScrollView) -> UIView? { previewImageView }
}

@MainActor
final class IOSNativeToolConsent: NSObject {
  private let presenter: () -> UIViewController?
  private var requestId: String?
  private var confirmationID: UUID?
  private var confirmationAnswered = false
  private var modal: UIViewController?
  private var answer: ((IOSNativeToolOutcome) -> Void)?
  init(presenter: @escaping () -> UIViewController?) { self.presenter = presenter }

  func cancel(_ id: String) {
    guard requestId == id else { return }
    requestId = nil
    confirmationID = nil
    confirmationAnswered = true
    finish(.failure("原工具调用已取消或引擎已更换，旧确认不能再执行。"))
  }
  private func finish(_ value: IOSNativeToolOutcome) {
    let callback = answer
    answer = nil
    let old = modal; modal = nil
    if let old, old.presentingViewController != nil {
      old.dismiss(animated: true) { callback?(value) }
    } else { callback?(value) }
  }
  private func present(_ controller: UIViewController) async -> IOSNativeToolOutcome {
    guard let host = presenter(), host.viewIfLoaded?.window != nil, host.presentedViewController == nil else {
      return .failure("确认界面当前不可用，请回到 DSH Go 后由用户重新发起。")
    }
    return await withCheckedContinuation { continuation in
      modal = controller
      answer = { continuation.resume(returning: $0) }
      host.present(controller, animated: true)
    }
  }
  private var foreground: Bool {
    UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
  }
  /// The same real sheet, for a tool that decides what happens after the answer itself.
  func confirm(
    _ request: IOSNativeToolRequest, title: String, detail: String, allow: String = "允许一次", deny: String = "拒绝",
    waitsForever: Bool = false, preview: Data? = nil
  ) async -> Bool {
    guard foreground else { return false }
    requestId = request.id
    let confirmation = UUID(); confirmationID = confirmation; confirmationAnswered = false
    defer { if confirmationID == confirmation { confirmationID = nil; requestId = nil } }
    let controller = IOSNativeToolApproval(heading: title, detail: detail, allow: allow, deny: deny, preview: preview) { [weak self] allowed in
      guard let self, self.requestId == request.id, self.confirmationID == confirmation,
        !self.confirmationAnswered else { return }
      self.confirmationAnswered = true
      self.finish(allowed ? .success("allowed-once") : .failure("declined"))
    }
    let expiry = Task { [weak self] in
      if waitsForever { return }
      try? await Task.sleep(nanoseconds: 30_000_000_000)
      guard !Task.isCancelled, let self, self.requestId == request.id, self.modal === controller else { return }
      self.finish(.failure("timed-out"))
    }
    let choice = await present(controller)
    expiry.cancel()
    return !choice.isError && requestId == request.id && confirmationID == confirmation && foreground
  }
}
