//
//  StatusView.swift
//  MunkiStatus
//
//  Copyright © 2026 The Munki Project. All rights reserved.
//

import SwiftUI

struct StatusView: View {
    @ObservedObject var session: StatusSession

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
                .offset(x: -1)
                .padding(.top, 20)
            Text(verbatim: session.message)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 280, height: 54, alignment: .top)
                .accessibilityIdentifier("status.message")
                .padding(.top, 35)
            progressBar
                .frame(width: 255, height: 20)
                .offset(x: -0.5)
                .accessibilityLabel(session.message)
                .accessibilityIdentifier("status.progress")
                .padding(.top, 4)
            Text(verbatim: session.detail)
                .font(.system(size: 11))
                .frame(width: 280, height: 48, alignment: .top)
                .accessibilityIdentifier("status.detail")
                .padding(.top, 10)
            Spacer(minLength: 0)
            if session.isStopButtonVisible {
                stopButton
                    .padding(.bottom, 24)
            }
        }
        .multilineTextAlignment(.center)
        .frame(width: 320, height: 338)
        .alert(
            NSLocalizedString("Restart Required", comment: ""),
            isPresented: $session.isShowingRestartAlert
        ) {
            Button(NSLocalizedString("Restart", comment: "")) {}
        } message: {
            Text(verbatim: NSLocalizedString(
                "Software installed or removed requires a restart. You will have a chance to save open documents.",
                comment: ""
            ))
        }
    }

    @ViewBuilder private var progressBar: some View {
        if let percentDone = session.percentDone {
            ProgressView(value: percentDone, total: 100)
                .progressViewStyle(.linear)
        } else {
            ProgressView()
                .progressViewStyle(.linear)
        }
    }

    private var stopButton: some View {
        Button(action: session.requestStop) {
            Text(verbatim: NSLocalizedString("Stop", comment: "Stop button title"))
                .frame(width: 108)
        }
        .disabled(!session.isStopButtonEnabled)
        .accessibilityIdentifier("status.stop")
    }
}
