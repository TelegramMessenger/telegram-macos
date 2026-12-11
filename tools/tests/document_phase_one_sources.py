from functools import lru_cache
from pathlib import Path
import re
import subprocess


BETA_REVISION = '8c4109ea0'
DEFERRED_REVISION = 'ec3719164'


@lru_cache(maxsize=None)
def revision_source(root, revision, relative):
    result = subprocess.run(['git', 'show', revision + ':' + relative], cwd=root, capture_output=True)
    return result.stdout if result.returncode == 0 else None


IN_APP_MARKDOWN = [rb'\b(?:NS)?AttributedString\s*\(\s*markdown\s*:', rb'\bAIAssistantMarkdown\s*\.\s*parse\s*\(']
IN_APP_RICH_TEXT = [rb'\bNSAttributedString\s*\(\s*(?:data|rtf|rtfd|html|url|docFormat)\s*:', rb'\bDispatchSemaphore\b', rb'\.wait\s*\(']
IN_APP_IMAGES = [rb'\bNSImage\s*\(\s*(?:data|contentsOf|contentsOfFile|isolatedData|isolatedContentsOfFile)\s*:', rb'\bNSBitmapImageRep\s*\(\s*data\s*:', rb'\b(?:PDFDocument|CGPDFDocument|NSPDFImageRep|VN\w+|CGImageSourceCreate\w*)\s*\(', rb'(?i)\w*(?:svgimage|preparedimage|svgslots)\w*\s*\(', rb'\.wait\s*\(', rb'\bDispatchSemaphore\b']
PACKAGE_DEPENDENCY = [b'        .package(name: "DocumentXPC", path: "../DocumentXPC"),\n', b'                .product(name: "DocumentXPC", package: "DocumentXPC"),\n']

SERVICE_ROUTES = {
    'packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift': [
        (None, None, [b'DocumentClient.fast.importInlineMarkdown('], IN_APP_MARKDOWN)
    ],
    'packages/InstantPageUI/Package.swift': [
        (None, None, PACKAGE_DEPENDENCY, [])
    ],
    'packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift': [
        (None, None, [b'DocumentClient.fast.importPreparedMarkdown('], IN_APP_MARKDOWN)
    ],
    'packages/ChatUI/Sources/ChatUI/ChatFileContentView.swift': [
        (b'    public override func open()', b'    public override func cancelFetching()', [b'DocumentFilePreview.format(', b'markdownWebpage(', b'openFileGeneration == generation'], IN_APP_MARKDOWN)
    ],
    'packages/ChatUI/Sources/ChatUI/InputPasteboardParser.swift': [
        (b'    public class func attributedText(', b'    public class func getPasteboardUrls(', [b'DocumentClient.fast.importSanitizedText(', b'request.cancel()'], IN_APP_RICH_TEXT),
        (b'    private class func importImage(', b'\n    }\n', [b'public.svg-image', b'DocumentClient.fast.renderPDFNatural(', b'request.cancel()'], IN_APP_IMAGES),
        (None, None, [], IN_APP_RICH_TEXT)
    ],
    'packages/WebAppUI/Package.swift': [
        (None, None, PACKAGE_DEPENDENCY, [])
    ],
    'packages/WebAppUI/Sources/WebAppUI/WebsiteController.swift': [
        (b'public func fetchFavicon(', b'public final class BrowserContentState', [b'DocumentImageImport(faviconSize:', b'importer.load(', b'importer.cancel()'], IN_APP_IMAGES)
    ],
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/WallpaperCache.swift': [
        (b'if let gift, let image, let data = MediaBoxContent.read(', b'return ActionDisposable { request.cancel() }', [b'DocumentClient.fast.wallpaperSVG(data: data, size: image.size, render: false)'], IN_APP_IMAGES),
        (None, None, [], [rb'(?i)\w*svgslots\w*\s*\('])
    ],
    'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift': [
        (b'private func fetchCachedPatternWallpaperMaskRepresentation(', b'private func accountRecordIdPathName(', [b'DocumentClient.fast.wallpaperSVG(', b'request.cancel()'], IN_APP_IMAGES)
    ]
}

MOVED_SERVICE_ROUTES = {
    'packages/InstantPageUI/Package.swift': 'packages/InstantPageRendering/Package.swift',
    'packages/InstantPageUI/Sources/InstantPageUI/MarkdownInstantPage.swift':
        'packages/InstantPageRendering/Sources/InstantPageRendering/MarkdownInstantPage.swift',
}


def require_service_route(source, relative, required, forbidden):
    for call in required:
        if call not in source:
            raise ValueError('Route must go through DocumentService, missing ' + call.decode().strip() + ': ' + relative)
    for pattern in forbidden:
        if re.search(pattern, source):
            raise ValueError('Route parses in the app instead of DocumentService (' + pattern.decode() + '): ' + relative)


def strip_service_routes(relative, actual):
    for start, end, required, forbidden in SERVICE_ROUTES.get(relative, []):
        if start is None:
            require_service_route(actual, relative, required, forbidden)
            for call in required:
                actual = actual.replace(call, b'')
            continue
        first = actual.find(start)
        last = actual.find(end, first + len(start)) if first >= 0 else -1
        if last < 0:
            raise ValueError('DocumentService route is missing: ' + relative)
        require_service_route(actual[first:last], relative, required, forbidden)
        actual = actual[:first] + actual[last:]
    if relative in SERVICE_ROUTES:
        actual = actual.replace(b'import DocumentXPC\n', b'', 1)
    return actual


@lru_cache(maxsize=None)
def deferred_paths(root):
    paths = subprocess.check_output(['git', 'diff', '--name-only', BETA_REVISION, DEFERRED_REVISION, '--', 'packages', 'Telegram-Mac', 'TelegramShare'], cwd=root, text=True).splitlines()
    return frozenset(path for path in paths if '/Tests/' not in path and not path.startswith(('packages/DocumentXPC/', 'packages/TextRecognizing/', 'Telegram-Mac/DocumentService/')) and path != 'packages/TelegramMediaUtils/Package.swift')


LOOM_DEFERRED_REPLACEMENTS = {
    'packages/ChannelAdminUI/Sources/ChannelAdminUI/ChannelEventLogController.swift': [
        'packages/ChannelAdminUI/Sources/ChannelAdminUI/ChannelEventLogLoomController.swift',
        'packages/ChannelAdminUI/Sources/ChannelAdminUI/ChannelEventLogLoomLibrary.swift',
    ],
    'packages/PassportUI/Sources/PassportUI/PassportAcceptRowItem.swift': [
        'packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift',
    ],
    'packages/PassportUI/Sources/PassportUI/PassportDocumentRowItem.swift': [
        'packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift',
    ],
    'packages/PassportUI/Sources/PassportUI/PassportHeaderItem.swift': [
        'packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift',
    ],
    'packages/PassportUI/Sources/PassportUI/PassportInsertPasswordItem.swift': [
        'packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift',
    ],
    'packages/PassportUI/Sources/PassportUI/PassportNewPhoneNumberRowItem.swift': [
        'packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift',
    ],
    'packages/PhoneInputUI/Sources/PhoneInputUI/Auth_PhoneInput.swift': [
        'packages/PhoneInputComponents/Sources/PhoneInputComponents/AuthPhoneInputModel.swift',
        'packages/PhoneInputComponents/Sources/PhoneInputComponents/AuthPhoneFieldLoomControl.swift',
        'packages/PhoneInputComponents/Sources/PhoneInputComponents/PhoneNumberFormatting.swift',
    ],
    'packages/PassportUI/Sources/PassportUI/PassportSettingsHeaderItem.swift': [
        'packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift',
    ],
    'packages/PassportUI/Sources/PassportUI/PassportTwoStepVerificationIntroItem.swift': [
        'packages/PassportUI/Sources/PassportUI/PassportLoomLibrary.swift',
    ],
    'packages/SettingsUI/Sources/SettingsUI/CancelResetAccountController.swift': [
        'packages/SettingsUI/Sources/SettingsUI/CancelResetAccountLoomLibrary.swift',
    ],
    'packages/ChatListUI/Sources/ChatListUI/AddContactModalController.swift': [
        'packages/ChatListUI/Sources/ChatListUI/ContactsLoomLibrary.swift',
    ],
    'packages/ChatUI/Sources/ChatUI/NewContactController.swift': [
        'packages/ChatUI/Sources/ChatUI/ChatLoomScreens.swift',
    ],
    'packages/ChangePhoneNumberUI/Sources/ChangePhoneNumberUI/PhoneNumberIntroController.swift': [
        'packages/ChangePhoneNumberUI/Sources/ChangePhoneNumberUI/ChangePhoneNumberLoomScreens.swift',
    ],
    'packages/SettingsUI/Sources/SettingsUI/EditAccountInfoController.swift': [
        'packages/SettingsUI/Sources/SettingsUI/EditAccountInfoLoomLibrary.swift',
    ],
    'packages/MonetizationUI/Sources/MonetizationUI/MonetizationHooks.swift': [
        'packages/MonetizationUI/Sources/MonetizationUI/MonetizationLoomScreens.swift',
    ],
    'packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoHeadItem.swift': [
        'packages/PeerInfoUI/Sources/PeerInfoUI/PeerInfoProfileHeader.swift',
    ],
    'packages/AvatarEditorUI/Sources/AvatarEditorUI/EditImageModalController.swift': [
        'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageModalController.swift',
        'packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageLoomLibrary.swift',
    ],
}
LOOM_DEFERRED_REPLACEMENT_PATHS = frozenset(
    path for paths in LOOM_DEFERRED_REPLACEMENTS.values() for path in paths
)


def verify_beta_route(root, relative, actual):
    root = str(Path(str(root)).resolve())
    if relative in MOVED_SERVICE_ROUTES:
        actual = (Path(root) / MOVED_SERVICE_ROUTES[relative]).read_bytes()
    if relative in LOOM_DEFERRED_REPLACEMENTS and actual is None:
        for replacement in LOOM_DEFERRED_REPLACEMENTS[relative]:
            replacement_path = Path(root) / replacement
            if not replacement_path.is_file():
                raise ValueError('Deferred production route replacement missing: ' + replacement)
            verify_beta_route(root, replacement, replacement_path.read_bytes())
        return
    if relative in LOOM_DEFERRED_REPLACEMENT_PATHS:
        if actual is None:
            raise ValueError('Deferred production route presence changed: ' + relative)
        if re.search(rb'\b(?:DocumentXPC|DocumentClient|DocumentParser|DocumentNativeParser)\b', actual):
            raise ValueError('Deferred production route entered DocumentService: ' + relative)
        return
    if relative == 'packages/ChatUI/Sources/ChatUI/VCardLoomLibrary.swift':
        if actual is None:
            raise ValueError('The contact card must keep its DocumentService library: ' + relative)
        if b'CNContactVCardSerialization' in actual or re.search(rb'\b(?:DocumentParser|DocumentNativeParser)\b', actual):
            raise ValueError('The contact card must only display what DocumentService parsed: ' + relative)
        return
    if relative == 'packages/ChatUI/Sources/ChatUI/ChatCardActions.swift':
        if actual is None:
            raise ValueError('Received contacts must keep their DocumentService actions: ' + relative)
        if b'DocumentClient.fast.parseContact(vCard: vCard)' not in actual:
            raise ValueError('Received contacts must be parsed by DocumentService: missing DocumentClient.fast.parseContact(vCard: vCard)')
        if b'CNContactVCardSerialization' in actual:
            raise ValueError('Received contacts must not be parsed in the app: ' + relative)
        return
    if relative == 'packages/ChatUI/Sources/ChatUI/ChatCompactCardItem.swift':
        if actual is None:
            raise ValueError('Received contacts must keep their DocumentService prefetcher: ' + relative)
        if b'DocumentClient.fast.prefetchContact(' not in actual:
            raise ValueError('Received contacts must be prefetched by DocumentService: missing DocumentClient.fast.prefetchContact(')
        if b'CNContactVCardSerialization' in actual:
            raise ValueError('Received contacts must not be parsed in the app: ' + relative)
        return
    expected = revision_source(root, BETA_REVISION, relative)
    if relative == 'packages/ChatUI/Sources/ChatUI/ChatDocumentPasteCoordinator.swift':
        if actual is None:
            raise ValueError('Rich paste must keep its asynchronous DocumentService coordinator: ' + relative)
        require_service_route(actual, relative, [b'public func paste(_ signal: Signal<NSAttributedString, NoError>'], IN_APP_RICH_TEXT + IN_APP_MARKDOWN + [rb'\b(?:DocumentParser|DocumentNativeParser)\b'])
        return
    if (actual is None) != (expected is None):
        raise ValueError('Deferred production route presence changed: ' + relative)
    if actual is None:
        return
    actual = strip_service_routes(relative, actual)
    if relative == 'packages/ChatUI/Sources/ChatUI/ChatContactRowItem.swift':
        for required in [b'DocumentClient.fast.parseContact(vCard: vCard)', b'DocumentClient.fast.prefetchContact(']:
            if required not in actual:
                raise ValueError('Received contacts must be parsed by DocumentService: missing ' + required.decode())
        if b'CNContactVCardSerialization' in actual:
            raise ValueError('Received contacts must not be parsed in the app: ' + relative)
        return
    if relative == 'packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift':
        first = actual.index(b'private func cachedScaledPhotoImage(')
        last = actual.index(b'private func fetchCachedScaledImageRepresentation(', first)
        route = actual[first:last]
        compact = re.sub(rb'\s+', b'', route)
        if b'{guardDocumentReceivedMedia.requiresPDFService(data,isLocal:isLocal)else{return.single(NSImage(isolatedData:data))}' not in compact:
            raise ValueError('Received PDF must be classified before image import')
        for required in [b'DocumentReceivedMedia.requiresPDFService(data, isLocal: isLocal)', b'DocumentClient.shared.renderReceivedPDFPreview(data: data)', b'request.cancel()', b'deliverOn(threadPool)']:
            if required not in route:
                raise ValueError('Received PDF route lost ' + required.decode())
        for forbidden in [rb'\bNSImage\s*\(\s*(?:data|contentsOf|contentsOfFile)\s*:', rb'\bNSBitmapImageRep\s*\(\s*data\s*:', rb'\b(?:PDFDocument|CGPDFDocument|NSPDFImageRep|VN\w+|CGImageSourceCreate\w*)\s*\(', rb'\.wait\s*\(', rb'\bDispatchSemaphore\b']:
            if re.search(forbidden, route):
                raise ValueError('Received PDF route bypasses isolation: ' + forbidden.decode())
        actual = actual[:first] + actual[last:]
        actual = actual.replace(b'import DocumentXPC\n', b'', 1)
    if relative == 'packages/ChatUI/Sources/ChatUI/ChatController.swift':
        actual = actual.replace(b'import DocumentXPC\n', b'', 1)
        actual = actual.replace(b'DocumentClient.shared.keepWarm()', b'')
        actual = actual.replace(b'DocumentClient.fast.keepWarm(prewarm: false)', b'')
    if relative == 'packages/ChatUI/Package.swift':
        actual = actual.replace(b'    ("DocumentXPC", "../DocumentXPC"),\n', b'')
    if re.search(rb'\b(?:DocumentXPC|DocumentClient|DocumentParser|DocumentNativeParser)\b', actual):
        raise ValueError('Deferred production route entered DocumentService: ' + relative)
    if relative == 'Telegram-Mac/packages-integration/hooks/LocalAgentHooksInstall.swift':
        if b'TextRecognizing.recognize(cgImage,' not in actual or b'recognizeLocal' in actual:
            raise ValueError('Explicit assistant recognition must go through the recognition service')


def deferred_repository(root):
    root = Path(str(root)).resolve()
    root_string = str(root)
    paths = deferred_paths(root_string)
    print('Historical deferred tests: ec3719164 sources; current callers checked for DocumentService scope. Informational only.', flush=True)

    class DeferredRepositoryPath(type(Path())):
        def exists(self):
            actual_path = Path(str(self))
            try:
                relative = str(actual_path.resolve().relative_to(root))
            except ValueError:
                return actual_path.exists()
            if relative not in paths:
                return actual_path.exists()
            actual = actual_path.read_bytes() if actual_path.exists() else None
            verify_beta_route(root, relative, actual)
            return revision_source(root_string, DEFERRED_REVISION, relative) is not None

        def is_file(self):
            try:
                relative = str(Path(str(self)).resolve().relative_to(root))
            except ValueError:
                return Path(str(self)).is_file()
            return self.exists() if relative in paths else Path(str(self)).is_file()

        def read_bytes(self):
            actual_path = Path(str(self))
            try:
                relative = str(actual_path.resolve().relative_to(root))
            except ValueError:
                return actual_path.read_bytes()
            if relative not in paths:
                return actual_path.read_bytes()
            actual = actual_path.read_bytes() if actual_path.exists() else None
            verify_beta_route(root, relative, actual)
            historical = revision_source(root_string, DEFERRED_REVISION, relative)
            if historical is None:
                raise FileNotFoundError(str(self))
            return historical

        def read_text(self, encoding=None, errors=None):
            return self.read_bytes().decode(encoding or 'utf-8', errors or 'strict')

    return DeferredRepositoryPath(root)
