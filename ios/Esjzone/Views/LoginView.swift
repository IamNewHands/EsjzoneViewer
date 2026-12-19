import SwiftUI

struct LoginView: View {
    @Environment(AppStore.self) private var store
    @State private var email: String = UserDefaults.standard.string(forKey: "esj.lastEmail") ?? ""
    @State private var password: String = ""
    @State private var isLoggingIn = false
    @State private var errorMessage: String?
    @State private var showPassword = false
    @FocusState private var focus: Field?

    private enum Field {
        case email
        case password
    }

    var body: some View {
        ZStack {
            LoginBackground()
            ScrollView {
                VStack(spacing: 24) {
                    header
                    card
                    footer
                }
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(store.palette.accent.opacity(0.16))
                    .frame(width: 92, height: 92)
                Image(systemName: "text.book.closed.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(store.palette.accent)
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            Text("Esjzone")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text("ESJ Zone 原生阅读体验")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 64)
    }

    private var card: some View {
        VStack(spacing: 14) {
            fieldRow(icon: "envelope.fill") {
                TextField("邮箱", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
            }

            fieldRow(icon: "lock.fill") {
                HStack(spacing: 8) {
                    Group {
                        if showPassword {
                            TextField("密码", text: $password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("密码", text: $password)
                        }
                    }
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { submit() }
                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showPassword ? "隐藏密码" : "显示密码")
                }
            }

            if let errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(errorMessage)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.footnote)
                .foregroundStyle(.red)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Button {
                submit()
            } label: {
                HStack(spacing: 8) {
                    if isLoggingIn {
                        ProgressView().controlSize(.small)
                    }
                    Text(isLoggingIn ? "正在登录…" : "登录")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
            }
            .buttonStyle(.glassProminent)
            .tint(store.palette.accent)
            .disabled(isLoggingIn || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
            .padding(.top, 2)

            Button {
                store.enterGuestMode()
            } label: {
                Text("先随便逛逛")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
            }
            .buttonStyle(.glass)

            mirrorStatus
        }
        .padding(20)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 20)
    }

    private var mirrorStatus: some View {
        HStack(spacing: 10) {
            ForEach(EsjzoneURL.domains, id: \.self) { domain in
                let logged = store.isLoggedIn(domain: domain)
                HStack(spacing: 5) {
                    Circle()
                        .fill(logged ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 6, height: 6)
                    Text(domain.replacingOccurrences(of: "www.", with: ""))
                        .font(.caption2)
                    Text(logged ? "已登录" : "未登录")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }
        }
        .padding(.top, 2)
    }

    private var footer: some View {
        VStack(spacing: 6) {
            Text("登录时将同时连接 esjzone.cc 与 esjzone.one 镜像")
            Text("会话 Cookie 仅保存在系统钥匙串中，不会上传到其他服务器")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
    }

    private func fieldRow<Content: View>(icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(store.palette.accent)
                .frame(width: 22)
            content()
                .font(.body)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func submit() {
        guard !isLoggingIn else { return }
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !password.isEmpty else {
            withAnimation(.snappy) { errorMessage = "请输入邮箱和密码" }
            return
        }
        focus = nil
        isLoggingIn = true
        withAnimation(.snappy) { errorMessage = nil }
        UserDefaults.standard.set(trimmed, forKey: "esj.lastEmail")
        Task { @MainActor in
            let outcome = await store.login(email: trimmed, password: password)
            isLoggingIn = false
            if case .failed(let message) = outcome {
                withAnimation(.snappy) { errorMessage = message }
            }
        }
    }
}

struct LoginBackground: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            Circle()
                .fill(store.palette.accent.opacity(0.22))
                .frame(width: 380, height: 380)
                .blur(radius: 70)
                .offset(x: -120, y: -260)
            Circle()
                .fill(store.palette.accentSoft.opacity(0.38))
                .frame(width: 320, height: 320)
                .blur(radius: 80)
                .offset(x: 140, y: 250)
        }
        .ignoresSafeArea()
    }
}
