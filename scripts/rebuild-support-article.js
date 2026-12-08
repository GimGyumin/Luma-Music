function rebuild(html, slug, lang, data) {
const ko=lang==='ko',root='/Luma-Music/'+lang+'/',lead=data[slug][ko?0:1],esc=s=>s.replace(/&/g,'&amp;').replace(/"/g,'&quot;').replace(/</g,'&lt;').replace(/>/g,'&gt;');
const main=html.match(/<main\b[^>]*>[\s\S]*?<\/main>/)?.[0],head=main?.match(/<header class="article-head[^"]*"[^>]*>[\s\S]*?<\/header>/)?.[0],title=head?.match(/<h1[^>]*>([\s\S]*?)<\/h1>/)?.[1],oldLead=head?.match(/<p class="page-head__lede">([\s\S]*?)<\/p>/)?.[1],meta=head?.match(/<div class="article-meta">([\s\S]*?)<\/div>/)?.[1],article=main?.match(/<article class="prose">([\s\S]*?)<\/article>/)?.[1];if(!main||!title||!meta||!article||!oldLead)throw Error('Unexpected template '+lang+'/'+slug);
let b=article;const replace=(a,c)=>{b=b.split(a).join(c)};const troubleshooting=slug.endsWith('-problems')||['cant-sign-in','cant-connect-to-server','quick-connect-issues','app-stability','library-missing-or-stuck'].includes(slug);
if(troubleshooting){b=b.replace(/<h2 id="(?:증상에-따른-추가-확인|checks-by-symptom)">[\s\S]*?<\/h2>/g,'');b=b.replace(/<h3(\b[^>]*)>([\s\S]*?)<\/h3>/g,'<h2$1>$2</h2>');if(ko){replace('시작하기 전에','먼저 확인할 사항');replace('먼저 다음 단계 시도하기','다음 단계 따르기');replace('그래도 해결되지 않는 경우','문제가 계속되는 경우');replace('이 작업들은 설정을 바꾸지 않으므로 부담 없이 시도할 수 있습니다.','다음 확인부터 시작합니다.');replace('이 작업은 되돌릴 것이 없고 가장 흔한 원인입니다.','');}else{replace('Try these steps first','Try these steps');replace('If it still doesn’t work','If the issue continues');replace('This changes nothing and is the most common cause.','');}}
if(ko){
const map=[['설정 → 음악 → 오디오 → 오디오 품질','프로필 → 설정 → 오디오 품질'],['설정 → 음악 → 오디오 → 노래 전환','프로필 → 설정 → 노래 전환'],['설정 → 음악 → 오디오','프로필 → 설정'],['설정 → 화면 및 가사 → 가사 및 번역 → 가사 출처','프로필 → 설정 → 가사 및 번역 → 가사 가져오기'],['설정 → 화면 및 가사 → 가사 및 번역','프로필 → 설정 → 가사 및 번역'],['설정 → 음악 → 보관함','프로필 → 설정 → 앨범 및 아티스트 정보 보강'],['설정 → 계정 → 외부 앱','프로필 → 외부 앱'],['설정 → 앱 → 공유','프로필 → 설정 → 공유'],['설정 → 앱 → 고급','프로필 → 설정 → 고급'],['설정 → 앱 → 도움말 및 지원','프로필 → 설정 → 도움말 및 지원'],['설정 → 다운로드 → 다운로드 품질','프로필 → 설정 → 다운로드 품질'],['설정 → 저장 공간 → 음악','설정 → 저장 공간 → 다운로드된 음악'],['저장 공간 → 음악','저장 공간 → 다운로드된 음악'],['설정 → 저장 공간','프로필 → 설정 → 저장 공간'],['프로필 → 프로필 →','프로필 →'],['계정 → 계정 정보 → 암호 변경','프로필 → 사용자 이름 → 비밀번호 변경'],['가사 글자 크기','가사 텍스트 크기'],['<strong>가사 출처</strong>','<strong>가사 가져오기</strong>'],['<strong>Gapless</strong>','<strong>갭리스 재생</strong>'],['<strong>Gapless 앨범에서는 끄기</strong>','<strong>갭리스 앨범에서는 끄기</strong>'],['<strong>Quick Connect 다시 시도</strong>','<strong>퀵 커넥트 다시 시도</strong>'],['<strong>자동 음악 저장소 지우기</strong>','<strong>자동 저장 음악 정리</strong>'],['<strong>가사 출처 바꾸기</strong>','<strong>가사 가져오기 변경</strong>'],['<strong>Apple Intelligence 프롬프트</strong>','<strong>Apple Intelligence 번역 프롬프트</strong>'],['<strong>API 키</strong>','<strong>OpenAI API Key</strong>'],['참고하십시오.','참고합니다.'],['확인하십시오.','확인합니다.'],['사용하십시오.','사용합니다.'],['선택하십시오.','선택합니다.'],['시도하십시오.','시도합니다.']];
map.forEach(([a,c])=>replace(a,c));
if(slug==='lyrics-translation'){replace('<strong>번역</strong>을 켭니다.','<strong>가사 번역</strong>을 켭니다.');replace('<strong>번역</strong>이 꺼져','<strong>가사 번역</strong>이 꺼져');replace('>Apple Translation<','>Apple 번역<');replace('>OpenAI Translation<','>OpenAI 번역<');replace('홈 위쪽의 프로필 버튼을 탭합니다.</li>\n<li><strong>프로필 → 설정 → 가사 및 번역</strong>으로 이동합니다.','프로필 버튼을 탭합니다.</li>\n<li><strong>설정</strong>을 탭한 다음 <strong>가사 및 번역</strong>을 선택합니다.');}
if(slug==='cant-sign-in'){replace('<code>https://</code>와 <code>http://</code>를 바꿔 시도해 봅니다.','서버에서 안내한 주소와 프로토콜을 사용합니다. 가능하면 HTTPS를 사용합니다.');replace('“사용자 이름 또는 암호가 올바르지 않습니다” 같은 오류','사용자 이름 또는 비밀번호 오류가 표시되는 경우');replace('자체 서명 인증서를 쓰는 서버라면 경고를 확인하고 신뢰할지 결정합니다.','인증서의 유효 기간과 호스트 이름을 확인하고 서버 관리자에게 문의합니다. 신뢰할 수 없는 인증서를 무시하지 않습니다.');}
if(slug==='quick-connect-issues')replace('<strong>사용자 이름 및 암호</strong>로 로그인합니다.','서버 주소 화면에서 계속을 탭하고 사용자 이름과 비밀번호로 로그인합니다.');
}else{const map=[['Settings → Music → Audio → Audio Quality','Profile → Settings → Audio Quality'],['Settings → Music → Audio → Song Transitions','Profile → Settings → Song Transitions'],['Settings → Music → Audio','Profile → Settings'],['Settings → Display &#x26; Lyrics → Lyrics &#x26; Translation → Lyrics Source','Profile → Settings → Lyrics &#x26; Translation → Lyrics Source'],['Settings → Display &amp; Lyrics → Lyrics &amp; Translation → Lyrics Source','Profile → Settings → Lyrics &amp; Translation → Lyrics Source'],['Settings → Display &#x26; Lyrics → Lyrics &#x26; Translation','Profile → Settings → Lyrics &#x26; Translation'],['Settings → Account → External Apps','Profile → External Apps'],['Settings → App → Sharing','Profile → Settings → Sharing'],['Settings → App → Advanced','Profile → Settings → Advanced'],['Settings → App → Help &#x26; Support','Profile → Settings → Help &#x26; Support'],['Settings → Downloads → Download Quality','Profile → Settings → Download Quality'],['Settings → Storage → Music','Settings → Storage → Downloaded Music'],['Storage → Music','Storage → Downloaded Music'],['Settings → Storage','Profile → Settings → Storage'],['Profile → Profile →','Profile →'],['Account → Account Info → Change Password','Profile → username → Change Password']];
map.forEach(([a,c])=>replace(a,c));if(slug==='cant-sign-in'){replace('Try switching between <code>https://</code> and <code>http://</code>.','Use the protocol configured on your server. Prefer HTTPS.');replace('An error such as “wrong username or password”','If you see a username or password error');replace('For a server with a self-signed certificate, review the warning and decide whether to trust it.','Check the certificate’s validity and hostname with your server administrator. Do not bypass an untrusted certificate.');}if(slug==='lyrics-translation'){replace('Turn on <strong>Translation</strong>.','Turn on <strong>Translate Lyrics</strong>.');}}
b=b.replace(/<p>\s*<\/p>/g,'').replace(/<li>\s*<\/li>/g,'');
const images={'now-playing-and-queue':['now-playing.webp','552','1200','Luma Music의 지금 재생 중 화면','Now Playing in Luma Music'],'lyrics':['lyrics-translation.webp','552','1200','가사 화면의 원문 및 번역','Original lyrics and translation in the lyrics view'],'lyrics-translation':['rc3-pronunciation.webp','900','1956','영어 가사와 한글 발음 표시 예시','Example of English lyrics with Korean pronunciation'],'artwork':['album-page.webp','706','1536','앨범 상세 화면의 아트워크','Artwork on an album detail screen'],'background-playback':['lock-screen.webp','706','1536','잠금 화면의 재생 컨트롤','Playback controls on the Lock Screen']};
if(images[slug]&&!b.includes('<img')){const [file,w,h,k,e]=images[slug],cap=ko?k:e;const fig='<figure class="support-screenshot"><img src="/Luma-Music/images/'+file+'" width="'+w+'" height="'+h+'" alt="'+esc(cap)+'" loading="lazy"><figcaption>'+esc(cap)+(ko?' (기존 공개 화면 예시)':' (example from a previous public build)')+'</figcaption></figure>';const heading=b.indexOf('<h2');b=heading>=0?b.slice(0,heading)+fig+b.slice(heading):b+fig;}
const readMeta=meta.replace(/<span>([\s\S]*?)<\/span>/g,'<p>$1</p>').replace('운영 체제: iOS 18.6, iPadOS 18.6','지원 운영 체제: iOS 및 iPadOS 18.6 이상').replace('Operating system: iOS 18.6, iPadOS 18.6','Supported OS: iOS and iPadOS 18.6 or later');
const feedback='<section class="support-feedback" data-pagefind-ignore data-yes="'+(ko?'이 문서를 계속 이용할 수 있습니다. 선택 내용은 전송되지 않습니다.':'You can continue using this article. Your selection is not sent.')+'" data-no="'+(ko?'추가 지원이 필요한 경우 아래 링크에서 문제를 신고할 수 있습니다. 선택 내용은 전송되지 않습니다.':'If you need more help, report a problem using the link below. Your selection is not sent.')+'"><div class="support-feedback-row"><strong>'+(ko?'도움이 되었습니까?':'Was this helpful?')+'</strong><button type="button" data-useful="yes" aria-pressed="false">'+(ko?'예':'Yes')+'</button><button type="button" data-useful="no" aria-pressed="false">'+(ko?'아니요':'No')+'</button></div><p class="support-feedback-status" role="status">'+(ko?'이 선택은 서버로 전송되지 않습니다.':'Your selection is not sent to a server.')+'</p><a hidden data-feedback-link href="'+root+'support/articles/report-a-problem/">'+(ko?'Luma Music 지원에 문의하기':'Get more help')+'</a></section>';
const nav='<nav class="support-article-nav" aria-label="'+(ko?'지원 탐색':'Support navigation')+'" data-pagefind-ignore><a class="support-article-brand" href="'+root+'support/">Luma Music '+(ko?'지원':'Support')+'</a><a href="'+root+'support/articles/">'+(ko?'모든 문서':'All articles')+'</a><button type="button" data-search-open aria-label="'+(ko?'지원 검색':'Search support')+'">'+(ko?'검색':'Search')+'</button></nav>';
const trail='<nav class="support-article-trail" aria-label="'+(ko?'현재 위치':'Breadcrumb')+'" data-pagefind-ignore><a href="'+root+'">Luma Music</a><span aria-hidden="true">›</span><a href="'+root+'support/">'+(ko?'지원':'Support')+'</a><span aria-hidden="true">›</span><span aria-current="page">'+title+'</span></nav>';
const newMain=main.match(/^<main\b[^>]*>/)[0]+nav+'<div class="support-reading"><header class="support-heading"><h1>'+title+'</h1><p class="support-lead">'+esc(lead)+'</p></header><article class="prose">'+b+'</article><div class="support-reviewed">'+readMeta+'<p>'+(ko?'설치한 앱 버전 및 서버에 따라 일부 메뉴와 기능이 달라질 수 있습니다.':'Some menus and features vary by installed app version and server.')+'</p></div>'+feedback+'</div>'+trail+'</main>';
let h=html.replace(main,newMain).replace(/<body\b/,'<body data-support-article="true"').replace(/(src="\/Luma-Music\/_astro\/SearchDialog\.astro_astro_type_script_index_0_lang\.Dv38skvl\.js)(?:\?[^"]*)?"/,'$1?v=support-article-v2"').replace('</head>','<link rel="stylesheet" href="/Luma-Music/support-article.css?v=2"></head>').replace('</body>','<script defer src="/Luma-Music/support-article.js?v=2"></script></body>');
// Keep description metadata in sync with the new introduction.
h=h.replace(/(<meta (?:name|property)="(?:description|og:description|twitter:description)" content=")[^"]*(")/g,'$1'+esc(lead)+'$2');
if(!h.includes('data-support-article="true"')||!h.includes('support-reading')||!h.includes('data-search-dialog')||!h.includes('</article>'))throw Error('Invalid output '+lang+'/'+slug);
return h;
}

const editorialCopy = {
  "about-luma-music": [
    "Luma Music으로 내 음악 서버의 보관함을 iPhone과 iPad에서 즐길 수 있습니다. 앱을 사용하기 전에 필요한 사항과 주요 기능을 알아봅니다.",
    "Luma Music lets you enjoy the library on your own music server on iPhone and iPad. Learn what you need to get started and what the app can do."
  ],
  "accessibility-in-luma-music": [
    "VoiceOver, 텍스트 크기, 동작 줄이기 등 Luma Music에서 사용할 수 있는 손쉬운 사용 기능을 알아봅니다.",
    "Learn about VoiceOver, text size, Reduce Motion, and other accessibility features in Luma Music."
  ],
  "add-a-server": [
    "서버 주소와 로그인 정보를 사용하여 Luma Music을 음악 서버에 연결하는 방법을 알아봅니다.",
    "Learn how to connect Luma Music to your music server using its address and your sign-in details."
  ],
  "airplay-problems": [
    "AirPlay 기기가 표시되지 않거나 소리가 들리지 않는 경우 다음 단계를 따릅니다.",
    "If your AirPlay device doesn’t appear or you can’t hear audio, follow these steps."
  ],
  "airplay": [
    "iPhone 또는 iPad에서 AirPlay를 사용하여 호환 스피커나 다른 기기로 음악을 스트리밍하는 방법을 알아봅니다.",
    "Learn how to stream music from your iPhone or iPad to a compatible speaker or other device using AirPlay."
  ],
  "app-stability": [
    "Luma Music이 멈추거나 예기치 않게 종료되는 경우 다음 단계를 시도합니다.",
    "If Luma Music stops responding or quits unexpectedly, try these steps."
  ],
  "artwork-problems": [
    "앨범 아트워크가 표시되지 않거나 잘못된 이미지가 나타나는 경우 수행할 작업을 알아봅니다.",
    "Learn what to do if album artwork is missing or an incorrect image appears."
  ],
  "artwork": [
    "앨범 아트워크를 사용하여 재생 화면의 색상과 배경이 어떻게 표시되는지 알아봅니다.",
    "Learn how album artwork shapes the colours and background in the player."
  ],
  "audio-quality": [
    "Wi-Fi, 셀룰러 및 다운로드에 사용할 오디오 품질을 변경하는 방법을 알아봅니다.",
    "Learn how to change audio quality for Wi-Fi, cellular streaming, and downloads."
  ],
  "background-playback": [
    "다른 앱을 사용하거나 iPhone 또는 iPad를 잠근 상태에서 음악을 재생하는 방법을 알아봅니다.",
    "Learn how to listen while using another app or while your iPhone or iPad is locked."
  ],
  "background-tasks-and-battery": [
    "다운로드, 보관함 준비, 아트워크 처리 등이 배터리와 백그라운드 작업에 미치는 영향을 알아봅니다.",
    "Learn how downloads, library preparation, and artwork processing affect background activity and battery use."
  ],
  "cant-connect-to-server": [
    "Luma Music이 음악 서버에 연결되지 않는 경우 주소, 네트워크 및 서버 상태를 확인합니다.",
    "If Luma Music can’t connect to your music server, check the address, network, and server status."
  ],
  "cant-sign-in": [
    "사용자 이름이나 비밀번호를 입력해도 음악 서버에 로그인할 수 없는 경우 수행할 작업을 알아봅니다.",
    "Learn what to do if you can’t sign in to your music server after entering your username and password."
  ],
  "change-server-settings": [
    "서버 주소와 계정 정보를 변경하거나 Luma Music에서 로그아웃하는 방법을 알아봅니다.",
    "Learn how to change your server address and account information, or sign out of Luma Music."
  ],
  "crossfade": [
    "크로스페이드를 사용하여 곡이 끝나고 다음 곡이 시작될 때의 페이드 길이를 변경할 수 있습니다.",
    "Use crossfade to adjust the fade between the end of a song and the beginning of the next."
  ],
  "dolby-atmos": [
    "서버에 Dolby Atmos 버전의 음원이 있는 경우 재생 및 다운로드 설정을 변경하는 방법을 알아봅니다.",
    "Learn how to change playback and download preferences when a Dolby Atmos version is available on your server."
  ],
  "download-problems": [
    "음악을 다운로드할 수 없거나 다운로드한 곡이 오프라인에서 재생되지 않는 경우 다음 단계를 따릅니다.",
    "If you can’t download music or downloaded songs won’t play offline, follow these steps."
  ],
  "downloads": [
    "좋아하는 곡과 앨범을 기기에 다운로드하여 인터넷에 연결하지 않고도 음악을 감상할 수 있습니다.",
    "Download songs and albums to your device so you can listen without an internet connection."
  ],
  "external-services": [
    "Luma Music에서 외부 앱으로 앨범을 열거나 앨범 및 아티스트 정보를 보강하는 방법을 알아봅니다.",
    "Learn how to open albums in external apps and enrich album and artist information in Luma Music."
  ],
  "gapless": [
    "갭리스 재생을 사용하면 지원되는 연속 트랙 사이에 재생기가 만드는 공백을 줄일 수 있습니다.",
    "Gapless playback removes player-introduced gaps between supported consecutive tracks."
  ],
  "install-and-update": [
    "공개된 IPA 파일을 사용하여 iPhone 또는 iPad에 Luma Music을 설치하거나 업데이트하는 방법을 알아봅니다.",
    "Learn how to install or update Luma Music on iPhone or iPad using a publicly released IPA file."
  ],
  "library-indexing": [
    "서버에 연결한 후 Luma Music이 보관함 정보를 준비하는 방법과 진행 상태를 확인하는 방법을 알아봅니다.",
    "Learn how Luma Music prepares your library after connecting to a server and how to check its progress."
  ],
  "library-missing-or-stuck": [
    "음악 보관함에 곡이 나타나지 않거나 업데이트가 완료되지 않는 경우 다음 단계를 시도합니다.",
    "If songs are missing from your library or preparation doesn’t finish, try these steps."
  ],
  "listenbrainz": [
    "ListenBrainz에 연결하여 청취 기록과 관련 기능을 사용하는 방법을 알아봅니다.",
    "Learn how to connect ListenBrainz to use listening history and related features."
  ],
  "lossless-audio": [
    "무손실 오디오의 의미와 음원, 서버, 재생 기기 및 출력 방식에 따른 제한을 알아봅니다.",
    "Learn what lossless audio means and how the source file, server, device, and output affect playback."
  ],
  "lyrics-problems": [
    "가사가 표시되지 않거나 음악과 맞지 않거나 번역이 나타나지 않는 경우 수행할 작업을 알아봅니다.",
    "Learn what to do if lyrics are missing, out of sync, or not translated."
  ],
  "lyrics-translation": [
    "가사 번역을 켜고 번역 엔진을 선택하거나 지원되는 가사의 발음을 표시하는 방법을 알아봅니다.",
    "Learn how to turn on lyric translation, choose an engine, and view pronunciation for supported lyrics."
  ],
  "lyrics": [
    "음악을 들으면서 가사를 보고 가사 가져오기 및 텍스트 크기 설정을 변경하는 방법을 알아봅니다.",
    "Learn how to view lyrics as you listen and change lyric source and text size preferences."
  ],
  "now-playing-and-queue": [
    "지금 재생 중 화면에서 음악을 제어하고 다음에 재생할 곡을 확인하는 방법을 알아봅니다.",
    "Learn how to control music in Now Playing and see which songs are coming up next."
  ],
  "play-music": [
    "음악 보관함에서 곡을 재생하고 재생 막대와 지금 재생 중 화면을 사용하는 방법을 알아봅니다.",
    "Learn how to play songs from your library and use the player bar and Now Playing."
  ],
  "playback-problems": [
    "음악 재생이 시작되지 않거나 재생 중 자주 멈추는 경우 다음 단계를 따릅니다.",
    "If music won’t start or frequently stops during playback, follow these steps."
  ],
  "playlists-and-favorites": [
    "보관함에서 플레이리스트를 만들고 곡을 추가하거나 즐겨찾기를 관리하는 방법을 알아봅니다.",
    "Learn how to create playlists, add songs, and manage favourites in your library."
  ],
  "privacy": [
    "Luma Music이 기기에 저장하는 데이터와 선택형 외부 서비스에서 사용하는 정보를 알아봅니다.",
    "Learn about data stored on your device and information used by optional external services."
  ],
  "quick-connect-issues": [
    "퀵 커넥트가 표시되지 않거나 코드 승인 후에도 로그인되지 않는 경우 수행할 작업을 알아봅니다.",
    "Learn what to do if Quick Connect doesn’t appear or sign-in doesn’t finish after you approve the code."
  ],
  "quick-connect": [
    "지원되는 Jellyfin 서버에서 퀵 커넥트를 사용하여 비밀번호 대신 승인 코드로 로그인할 수 있습니다.",
    "On a supported Jellyfin server, use Quick Connect to sign in with an approval code instead of a password."
  ],
  "report-a-problem": [
    "Luma Music에 문제가 있는 경우 필요한 정보를 확인하고 문제를 신고하는 방법을 알아봅니다.",
    "Learn what information to gather and how to report a problem with Luma Music."
  ],
  "search": [
    "Luma Music에서 보관함의 곡, 앨범 및 아티스트를 검색하는 방법을 알아봅니다.",
    "Learn how to search your Luma Music library for songs, albums, and artists."
  ],
  "set-up-luma-music": [
    "처음 실행하는 Luma Music을 설정하고 음악 서버에 로그인한 후 보관함을 준비하는 방법을 알아봅니다.",
    "Learn how to set up Luma Music for the first time, sign in to your music server, and prepare your library."
  ],
  "siri-and-shortcuts": [
    "Siri 및 단축어를 사용하여 지원되는 Luma Music 기능을 실행하는 방법을 알아봅니다.",
    "Learn how to use Siri and Shortcuts to run supported Luma Music actions."
  ],
  "storage-and-cache": [
    "Luma Music에서 다운로드한 음악과 임시 캐시가 사용하는 저장 공간을 확인하고 관리하는 방법을 알아봅니다.",
    "Learn how to check and manage the space used by downloaded music and temporary caches."
  ],
  "storage-problems": [
    "Luma Music이 예상보다 많은 저장 공간을 사용하는 경우 데이터를 확인하고 필요한 항목만 정리합니다.",
    "If Luma Music uses more storage than expected, check what is taking up space and clear only what you need."
  ],
  "supported-servers": [
    "Luma Music과 함께 사용할 수 있는 음악 서버 및 연결에 필요한 조건을 알아봅니다.",
    "Learn which music servers work with Luma Music and what is required to connect."
  ],
  "system-requirements": [
    "Luma Music을 설치하고 사용하려면 어떤 기기와 운영 체제, 음악 서버가 필요한지 알아봅니다.",
    "Learn which devices, operating systems, and music servers you need to use Luma Music."
  ],
  "use-your-library": [
    "보관함에서 앨범, 아티스트, 곡, 플레이리스트 및 다운로드한 음악을 찾는 방법을 알아봅니다.",
    "Learn how to find albums, artists, songs, playlists, and downloaded music in your library."
  ],
  "volume-leveling": [
    "음량 보정을 사용하여 ReplayGain 정보가 있는 음악의 음량 차이를 줄일 수 있습니다.",
    "Use volume leveling to reduce differences in loudness for music with ReplayGain information."
  ],
  "widgets": [
    "iPhone 또는 iPad에 Luma Music 위젯을 추가하고 음악 정보를 표시하는 방법을 알아봅니다.",
    "Learn how to add Luma Music widgets to your iPhone or iPad and display music information."
  ]
};
