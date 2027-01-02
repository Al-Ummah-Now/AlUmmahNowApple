"""Which calls the apps' services make, and which of them the QA read check asks (QAReadCheckTests.swift).

`test_qa_reads.py` fails on a pull request when a service gets a new call that is neither in the check nor listed below
with the reason it is not.
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Packages/AUNCoreBridge/Sources/AUNCoreBridge"
CHECK = ROOT / "Packages/AUNCoreBridge/Tests/AUNCoreBridgeTests/QAReadCheckTests.swift"
# Samples and stand-ins that ask no server.
STAND_IN = re.compile(r"^(Fixture|Sample|AdminSample|Noop|NoViewer|Null|Unavailable|Unsupported|Guest|Fixed|Memory)")

# Reason: {type: calls}. "*" is every call of the type.
NOT_CHECKED = {
    "carries other calls and reads no answer of its own": {
        "APITransport": "*", "StudioHTTPClient": "*", "ViewerHTTP": "*", "AdminHTTP": "*",
        "AccountAuthSession": "*", "AccountSessionAdapter": "*",
        "URLSessionTextSocket": "*",
    },
    "changes something, and the check leaves nothing behind": {
        "NativeAdminAlerts": "set", "NativeAdminChecks": "set",
        "NativeAdminDecisions":
            "decide decideAccess decideApproval decideCategory decideKids decideMessage send",
        "NativeAdminPeople": "change",
        "NativeAdminWork": "ask close retry",
        "NativeAdsService": "count",
        "NativeAppPushService": "register unregister",
        "NativeCatalogService": "setChannelSubscription setVideoLike",
        "NativeCommunityService": "createPost deletePost editPost setLiked vote",
        "NativeEngagementService": "report setBell setLiked setSubscribed",
        "NativeLibraryService":
            "add clearHistory createPlaylist deletePlaylist recordWatch remove removeFromHistory reorder setHistoryPaused "
            "setWatchLater updatePlaylist",
        "NativeLiveChatService": "moderate send setReminder",
        "NativeLiveService": "beat removeOwnMessage",
        "NativeNotificationsService": "markAllRead markSeen setCollaborationNotices setRead updateQuietHours",
        "NativeOfflineDownloadsService": "createDownload",
        "NativePostCommentsService": "delete edit post setLiked",
        "NativeVideoCommentsService": "delete edit post setLiked",
        "NativeReviewService":
            "answer claim decide recordCapture register removeMissed reveal saveMissed send setClean unregister",
        "NativeStudioService":
            "acceptCreatorTerms acceptInvite addAsset addToPlaylist addToPlaylists answerCollaboration bulkSchedule "
            "bulkUpdate cancelCaptionJob cancelInvite cancelRenditions changeRole completeRenditions completeUpload "
            "createChannel createLiveStream createRenditions declineInvite deleteAsset deleteCaptionVersion "
            "deleteLiveStream deleteVideos endLiveStream hideCommentAuthor initiateUpload invite moderateHeldComment "
            "publishCaptionVersion publishNow purgeVideos putRenditionFile removeMember reportHeldComment "
            "reportUploadFailure reprocessVideo restoreVideos saveBrandKit saveCaptionVersion "
            "saveCollaborationSettings saveCollaborators schedule sendLiveChat setLanguage startCaptionJob "
            "startCaptionTranslations startLiveStream submitOnDeviceTranscript unpublishCaptionVersion "
            "updateLiveStream updateVideo",
        "NativeSubscriptionFeed": "markAllVisited markVisited resubscribe unsubscribe",
        "NativeTUSUploadEngine": "*", "TUSTransfer": "*",
        "NativeVideosProfileService": "create",
        "NativeViewerBlocks": "block merge unblock",
        "NativeAttestationService": "*",
    },
    "an answer it can't read is no ad and no error, so a check would see nothing; AdsTests reads the contract's example": {
        "NativeAdsService": "ads check",
    },
    "part of deleting the account": {"AccountDeletion": "*", "DeletionDevice": "*", "NativeDeletionService": "*"},
    "part of a passkey sign-in, which needs a device": {"NativePasskeyService": "*"},
    "answers with a stream key, which stays out of CI": {"NativeStudioService": "encoderIngest liveIngest"},
    "only for an upload that is under way": {"NativeStudioService": "resumeUpload uploadFinishBy"},
    "asks no server": {"NativeStudioService": "tusEndpoint", "NativeCatalogService": "ownsChannel", "StoreInstallSource": "*"},
    "a file as it is, with no fields to read": {"NativeReviewService": "audio media", "NativeStudioService": "downloadCaptionVersion"},
    "asked by NativeAdminDecisions.list and .detail": {
        "NativeAdminDecisions":
            "access accessRequest approval approvals categories get kids kidsVideo message messages suggestion",
    },
    "asked by NativeAdminFigures.overview": {"NativeAdminFigures": "ask"},
    "goes through Core, whose reads the desktop apps' check asks": {"CoreBridge": "loadDuplicateLibrary"},
    "needs an app installed from a store; its answer has its own contract test": {"NativeAppUpdateService": "check"},
}


def calls(sources=None):
    """{type: {its calls}} of every async function a service of the package offers."""
    texts = sources if sources is not None else [
        path.read_text(encoding="utf-8") for path in sorted(SOURCES.rglob("*.swift"))]
    protocols = {name for text in texts for name in re.findall(r"^(?:public )?protocol (\w+)", text, re.M)}
    found = {}
    for text in texts:
        lines, owner = text.split("\n"), None
        for number, line in enumerate(lines):
            if start := re.match(r"(?:[@\w]+ )*(?:struct|class|actor|extension|enum|protocol) (\w+)", line):
                owner = start[1]
                continue
            call = re.match(r"    ((?:@?\w+ )*)func (\w+)", line)
            if not call or owner is None or owner in protocols or "private" in call[1] or STAND_IN.match(owner):
                continue
            signature, following = line, number
            while "{" not in signature and following + 1 < len(lines):
                following += 1
                signature += lines[following]
            if " async" in signature.split("{")[0]:
                found.setdefault(owner, set()).add(call[2])
    return found


def checked(text=None):
    """{type: {calls}} the check asks. A name counts only when the code that follows it makes that call."""
    text = text if text is not None else CHECK.read_text(encoding="utf-8")
    found = {}
    for name in re.finditer(r'(?:read|list)\("(\w+)\.(\w+)"', text):
        following = re.split(r'(?:read|list|leaveOut)\("', text[name.end():], maxsplit=1)[0]
        if re.search(rf"\.{name[2]}\(", following):
            found.setdefault(name[1], set()).add(name[2])
    return found


def problems(offered, asked, not_checked):
    """What is wrong, in words: calls nobody accounts for, and names that no longer exist."""
    excused, wrong = {}, []
    for types in not_checked.values():
        for owner, names in types.items():
            excused.setdefault(owner, set()).update(offered.get(owner, set()) if names == "*" else names.split())
            if owner not in offered:
                wrong.append(f"{owner} is listed in NOT_CHECKED, but there is no such service")
    for owner, names in sorted(offered.items()):
        for name in sorted(names - asked.get(owner, set()) - excused.get(owner, set())):
            wrong.append(f"{owner}.{name} is not in QAReadCheckTests.swift. Add it there if it reads, or to NOT_CHECKED in "
                         "scripts/qa_reads.py with the reason if it does not")
    for owner in sorted(asked.keys() | excused.keys()):
        for name in sorted((asked.get(owner, set()) | excused.get(owner, set())) - offered.get(owner, set())):
            wrong.append(f"{owner}.{name} is named, but there is no such call")
        for name in sorted(asked.get(owner, set()) & excused.get(owner, set())):
            wrong.append(f"{owner}.{name} is in the check and in NOT_CHECKED")
    return wrong
