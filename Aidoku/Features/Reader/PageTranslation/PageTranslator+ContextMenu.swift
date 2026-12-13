//
//  PageTranslator+ContextMenu.swift
//  Aidoku
//
//  Created by atakan72 on 12/12/26.
//

import UIKit

@available(iOS 18.0, *)
extension PageTranslator {
    /// Context menu action for a shown page to show its original or its translation. `setImage` shows another image of the page.
    func contextMenu(page: Page, image: UIImage, setImage: @escaping @MainActor (UIImage) -> Void) -> UIMenu? {
        // split pages are cut from the translated page
        guard page.image == nil, context.sourceCode != context.targetCode else { return nil }
        let action = if let original = image.pageTranslationOriginal {
            UIAction(title: NSLocalizedString("SHOW_ORIGINAL"), image: UIImage(systemName: "eye")) { _ in
                setImage(original)
            }
        } else {
            UIAction(title: NSLocalizedString("SHOW_TRANSLATION"), image: UIImage(systemName: "translate")) { _ in
                Task {
                    if let translated = await self.translate(image, page: page) {
                        setImage(translated)
                    }
                }
            }
        }
        return UIMenu(options: .displayInline, children: [action])
    }
}
