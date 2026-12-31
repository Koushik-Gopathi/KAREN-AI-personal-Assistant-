/// Which of Karen's tools go to the Brain with a question. Sending all of them made every question about 4,700
/// tokens, and the free Brain then said it was busy after one or two.
///
/// The core goes with every question. A group is added when the user's words, the last turns or a running Protocol
/// point to it ([groupsFor]). When nothing does and it may be a request, every group goes. If the wrong ones went,
/// the Brain gets the missing one with [MoreTools] in the same turn, so nothing Karen can do is out of reach.
///
/// **A new tool:** put its name in the group it belongs to below, and in that group's words anything people say for
/// it that isn't there yet. test/tool_groups_test.dart fails until both are done.
library;

import 'chats.dart' show Turn;
import 'tools.dart';

enum ToolGroup {
  core('', {'web_search', 'remember', 'forget', 'run_protocol'}),

  people(
    'call, SMS, WhatsApp, contacts',
    {'call_number', 'send_sms', 'whatsapp_message', 'find_contact', 'who_is'},
    latin: r"call(?:s|ed|ing)?|cal|cole|kall|(?:re)?dial\w*|phone|ring|(?:talk|speak) to|connect me|"
        r"on the line|can you reach|get hold of|(?<=^|karen )cold \w+(?=$)|share|mention|invite|numbers?|"
        r"contacts?|what'?s ?(?:app|up)\w*|what sapp?|whats ?ap+|w[ah]?ats? ?ap+|vat'?s ?app?|messages?|"
        r"massages?|msgs?|text(?:s|ed|ing)?|sms|dm|ping\w*|send\w*|sent|forward|drop|write to|"
        r"update (?!me\b)\w+|voice app|reply|replied|respond|answer (?:him|her|them)|tell(?! me\b| us\b)|told|"
        r"ask(?! me\b)|say|inform|convey|wish|let \w+(?: \w+)? know|chepp\w*|pamp\w*|pett\w*|bhej\w*|\w+ ko|"
        r"(?:forget|who) (?:who )?\w+ is(?=\W*$)|(?:some(?:one|body)|another person) else|(?<=^)\w+ (?:ante|matlab|means) (?!en|em|ye|kya)\w+(?=\W*$)|"
        r"bol(?:o|na|do|dena)?|likh\w*|sandesh|jawab|adug\w*",
    telugu: 'కాల్|ఫోన్|డయల్|మెసేజ|మేసేజ|వాట్స|వాట్ప|ఎస్ఎంఎస్|పంప|చెప్ప|నంబర|నెంబర|కాంటాక్ట|రిప్లై|అడుగు|జవాబ|మాట్లాడ|'
        r'^\S+ అంటే (?!ఏ|ఎ)\S+(?=\W*$)',
    hindi: 'कॉल|काल कर|फोन|डायल|मैसेज|मेसेज|व्हाट्स|वॉट्स|वाट्स|व्हाट्प|भेज|बता|बोल|कह|लिख|नंबर|नम्बर|कॉन्टैक्ट|कांटेक्ट|'
        'संदेश|एसएमएस|जवाब|रिप्लाई|पूछ|बधाई|बात करा|'
        r'^\S+ मतलब (?!क्या)\S+(?=\W*$)',
  ),

  notifications(
    'read notifications and new messages',
    {'read_notifications'},
    latin: r"notif\w*|notific\w*|unread|missed|messages?|massages?|msgs?|texts?|texted|e-?mails?|mails?|inbox|"
        r"gmail|what'?s ?app|whats ?ap+|alerts?|who (?:\w+ )?called|saying|sent|wrote|replied|messaged|pinged|"
        r"(?:what'?s|anything|something) new|(?:is there|there's) (?:anything|something)|anything from|came|"
        r"emaina|kya bola|did i miss|updates?|(?:is|was) \w+ saying|"
        r"what (?:did|does|has) (?:\w+ ){1,4}(?:say|said|send|sent|want|write)|vachin\w*|vachay\w*|vacch\w*|"
        r"aay[aei]|aaye",
    telugu: 'నోటిఫి|మెసేజ|మేసేజ|మెయిల్|వాట్స|వచ్చి|వచ్చా|వచ్చే|పంపాడ|పంపింది|పంపారు|ఏమైనా',
    hindi: 'नोटिफि|मैसेज|मेसेज|मेल|व्हाट्स|वॉट्स|सूचना|आया|आये|आए|आई|भेजा|क्या बोला|क्या कहा',
  ),

  watching(
    "choose chats and email senders to read, forget messages, the user's names",
    {'choose_chat', 'unchoose_chat', 'chosen_chats', 'set_my_names', 'forget_messages'},
    latin: r"watch\w*|(?:un)?follow\w*|track\w*|monitor\w*|keep an eye|eye on|stop reading|start reading|"
        r"read (?:the |my |our )?(?:\w+ ){0,3}(?:chats?|groups?|emails?|mails?)|(?:e-?)?mails? from|groups?|"
        r"chosen|which (?:chats?|people|e-?mails?|senders?)|my names? (?:is|are)|my name's|"
        r"(?:they|people|friends|everyone) calls? me|call me|nick ?names?|go by|goes by|"
        r"(?:forget|delete|erase|clear|remove|wipe) (?:\w+ ){0,4}(?:messages?|chats|msgs?|e-?mails?|mails?)|"
        r"(?:messages?|msgs?|mails?) (?:delete|clear|hata\w*|mita\w*|teese\w*|tise\w*)|peru|mera naam|"
        r"mujhe \w+ bula\w*|nazar|gamaninch\w*|choost\w*|chust\w*|marchi\w*|bhool ja\w*|bhul ja\w*",
    telugu: 'గ్రూప|గమనించ|చూస్తూ|చూడటం|చూడడం|చాట్లు|చాట్స|పేరు|అని పిలు|మెసేజ.*(?:మర్చిపో|మరచిపో|మరిచిపో|డిలీట్|తీసెయ్)|మెయిల్',
    hindi: 'ग्रुप|नजर|देखते रह|देखना बंद|पढ़ना बंद|चैट्स|नाम|बुलाते|(?:मैसेज|मेसेज|मेल).*(?:भूल|डिलीट|मिटा|हटा)|मेल',
  ),

  planner(
    'Offers ("anything for me?") and Deadlines: exams, assignments, submissions, fees',
    {
      'offers_waiting', 'answer_offer', 'never_offers', //
      'add_deadline', 'deadline_done', 'whats_due', 'change_deadline', 'deadline_info',
    },
    latin: r"exams?|exam's|examination\w*|mid ?terms?|mids|(?:end )?sems?|semester|internals?|practicals?|"
        r"seminars?|project (?:review|submission)|registration|(?<!speed )tests?|quiz\w*|viva|interviews?|"
        r"assignments?|home ?work|submi\w*|records?|dead ?lines?|dew|due|(?:what'?s|anything|something) do|"
        r"fees?|bills? (?:due|to pay|before|by)|pay (?:\w+ ){0,3}bills?|last (?:date|day)|coming up|upcoming|"
        r"hall ticket|expir\w*|renew\w*|offers?|offering|any ?thing (?:for|4|four) (?:me|us)|"
        r"any ?thing (?:new|waiting|pending)|(?:can|could) you (?:do for me|help me with)|"
        r"(?:got|have|something|kuch) for me|you noticed?|should know|any reminders|suggest\w*|"
        r"(?:never|stop|don't|again) (?:\w+ ){0,3}remind\w*|study plans?|days? before|finish(?:ed)?|completed|"
        r"postpon\w*|prepon\w*|pending|pariksha\w*|imtihan|na+ ?ko+sam|mere (?:liye|lie)|jama|aakhri|gaduvu|"
        r"ayipoy\w*",
    telugu: 'పరీక్ష|ఎగ్జా|ఎక్జా|ఎగ్జామ్|అసైన్మెంట|సబ్మి|డెడ్లైన|డెడ్ లైన|ఫీజ|ఫీస|గడువు|ఆఫర|నా కోసం|నాకోసం|నాకేమైనా|నాకు ఏమైనా|ఏమైనా ఉందా|'
        'చివరి తేదీ|పూర్తి|అయిపోయి|రికార్డ|వైవా|ప్రాక్టికల|ఇంటర్వ్యూ|వాయిదా|ఎన్ని రోజుల ముందు|స్టడీ ప్లాన',
    hindi: 'परीक्षा|एग्जाम|एग्ज़ाम|इम्तिहान|असाइनमेंट|सबमि|डेडलाइन|फीस|आखिरी तारीख|अंतिम त|ऑफर|मेरे लिए|जमा|पूरा|पूरी|खत्म|रिकॉर्ड|'
        'इंटरव्यू|प्रैक्टिकल|वाइवा|स्टडी प्लान|दिन पहले|बाकी',
  ),

  calendar(
    'alarms, timers, calendar events',
    {'set_alarm', 'set_timer', 'calendar_events', 'add_calendar_event'},
    latin: r"alarms?\w*|alaram\w*|a ?lamb?|alaam|wake\w*|timers?|time her|count ?down|stop ?watch|snooze|"
        r"calend[ae]r\w*|calander\w*|meetings?|meet|events?|appointments?|schedul\w*|agenda|plans?|my day|"
        r"my week|happening this|coming up|on for|visit|trip|tour|book a|block|dinner|lunch|party|holiday|"
        r"save the date|(?:to|up|me) (?:\w+ )?(?:by|at) \d+|remind\w*|remainder\w*|busy|"
        r"(?:am i|are we|i'?m) free|what(?:'s| is| do i have)?(?: \w+)? (?:on )?(?:today|tomorrow)|birthday|"
        r"wedding|function|(?:any|my|next|have|a) class(?:es)?|min(?:ute)?s?|hours?|seconds?|o'?clock|"
        r"\d{1,2}(?:[:. ]\d\d)? ?(?:am|pm|a\.m|p\.m)|nimish\w*|nimush\w*|gant\w*|lep\w*|gu?r?thu ?ch\w*|gurt\w*|"
        r"jaga\w*|utha\w*|minat|ghant\w*|baje|yaad dil\w*",
    telugu: 'అలార|టైమర|క్యాలెండ|క్యాలండ|కేలెండ|కాలెండ|మీటింగ|ఈవెంట|అపాయింట|షెడ్యూల|లేపు|లేపం|నిమిష|గంట|రిమైండ|గుర్తు ?చె?య|'
        'గుర్తు చెయ్|పుట్టినరోజు|సెకన్|ప్రోగ్రామ',
    hindi: 'अलार्म|अलाम|टाइमर|टायमर|कैलेंडर|कैलेण्डर|कलेंडर|मीटिंग|इवेंट|अपॉइंट|शेड्यूल|जगा|उठा|मिनट|घंटे|घंटा|बजे|सेकंड|'
        'याद दिला|रिमाइंड|जन्मदिन|प्रोग्राम|प्लान',
  ),

  phone(
    'flashlight, volume, battery, settings pages (Wi-Fi, Bluetooth...), speed test, listening in the background',
    {
      'flashlight', 'phone_volume', 'battery_status', 'open_phone_settings', 'speed_test', 'background_listening', //
    },
    latin: r"fl[ae]sh ?(?:light)?\w*|torch\w*|touch light|lights?|bright\w*|volume\w*|wallum|valume|sound\w*|"
        r"loud\w*|quiet\w*|silen\w*|(?:un)?mut(?:e|ed)|batt?[ea]?r\w*|charg\w*|power|juice|die|percent\w*|mbps|"
        r"connection|hear(?:ing)? me|(?:hear|can't) you|wi-? ?fi|why ?fi|wife i|internet|net|network|speed\w*|"
        r"ping|blue ?tooth\w*|data|hot ?spot|location|gps|settings?|do not disturb|dnd|(?:aero|air)plane|"
        r"flight mode|dark mode|display|(?:turn|switch|put) (?:\w+ ){0,3}(?:on|off|up|down)|listen\w*|"
        r"back ?ground|shabd\w*|velugu\w*|pench\w*|penchu|tagginch\w*|taggin\w*|aapu|vin(?:u|tu\w*|adam)|awa+z|"
        r"aawa+z|batti|jala\w*|bujha\w*|badha\w*|kam kar\w*|band kar\w*|chalu\w*|sun(?:te|na|ti)",
    telugu: 'ఫ్లాష|టార్చ|లైట|వెలుగ|వాల్యూమ|వాల్యుమ|సౌండ|శబ్ద|మ్యూట|బ్యాటరీ|బాటరీ|ఛార్జ|చార్జ|వైఫై|వై ?-?ఫై|ఇంటర్నెట|నెట్|స్పీడ|'
        'బ్లూటూత|సెట్టింగ|డేటా|లొకేషన|వింటూ|వినడం|వినటం|వినండి|బ్యాక్గ్రౌండ|పెంచ|తగ్గించ|ఆఫ్|ఆన్|ఆపు|ఆపే',
    hindi: 'फ्लैश|फ्लॅश|टॉर्च|टार्च|लाइट|बत्ती|रोशनी|वॉल्यूम|वोल्यूम|वॉल्युम|आवाज|साउंड|म्यूट|बैटरी|बैट्री|चार्ज|वाई ?-?फाई|इंटरनेट|'
        'नेट|स्पीड|ब्लूटूथ|सेटिंग|डेटा|डाटा|लोकेशन|सुनते|सुनना|सुनती|बैकग्राउंड|बढा|कम कर|बंद कर|चालू|जला|बुझा|ऑन|ऑफ',
  ),

  apps(
    'open apps and links, directions in Maps',
    {'open_phone_app', 'open_link', 'navigate_to'},
    latin: r"open\w*|launch\w*|start|go to|play\w*|apps?|application|you ?tube|insta\w*|spotify|chrome|"
        r"facebook|telegram|snap ?chat|camera|selfie|google|gmail|links?|search (?:\w+ )?on|listen to|"
        r"(?:web ?)?sites?|browser|url|www|\w+ ?(?:\.|dot) ?(?:com|in|org|dev|net|edu)|maps?|navigat\w*|"
        r"direction\w*|route|(?:way|road) to|(?:get|reach|go|drive|walk|take me|going) (?:to|there|home)|reach|"
        r"drive|near(?:by|est| me)|closest|lost|traffic|hospital|order|look up|how far|location of|petrol|atm|"
        r"songs?|music|videos?|khol\w*|chala\w*|gaan\w*|gana|pa+ta\w*|ter[au]v\w*|therav\w*|theruv\w*|daari|"
        r"dari|ra+sta|le cha?l\w*|vell\w*|jaana|jana",
    telugu: 'ఓపెన|తెరువ|తెరవ|తెరిచ|తెరు|యాప|ప్లే|పాట|యూట్యూబ|ఇన్స్టా|కెమెరా|మ్యాప|దారి|రూట్|నావిగేట|నావిగేష|డైరెక్షన|వెళ్ళ|వెళ్ల|'
        'వెళ్|లింక|వెబ్సైట|వెబ్ సైట|స్టార్ట|వీడియో|దగ్గర్లో|హాస్పిటల',
    hindi: 'खोल|ओपन|ऐप|एप|चला|प्ले|गाना|गाने|यूट्यूब|इंस्टा|कैमरा|मैप|रास्त|नेविगे|डायरेक्शन|ले चल|जाना|पहुंच|पहुँच|लिंक|वेबसाइट|'
        'स्टार्ट|वीडियो|बजा|पास में|एटीएम|अस्पताल',
  ),

  news(
    'news, weather, the daily briefing, the city the user is in',
    {'get_news', 'get_weather', 'daily_briefing', 'set_city'},
    latin: r"news|headlines?|happening|going on|breaking|trending|cricket|sports|politics|wind\w*|pour\w*|"
        r"summary of|on for|cloud\w*|outside|jacket|temprature|breef\w*|today look|weather\w*|whether|rain\w*|"
        r"umbrella|temperature|forecast|climate|degrees?|sunny|hot|cold|storm\w*|cyclone|humid\w*|brief\w*|"
        r"good morning|my (?:day|morning)|morning|catch me up|v[a]+rth\w*|vaarta\w*|va+ta+varan\w*|varsh\w*|"
        r"va+na|enda|chali|mausam|khabar\w*|samacha+r|ba+rish\w*|garmi|tha?nd\w*|din kaisa|"
        r"(?:i'?m|i am|we'?re|we are) (?:\w+ )?in|i (?:\w+ )?(?:live|stay|moved|shifted)|(?:my|wrong|which|what) (?:city|town)|"
        r"\w+ ?lo (?:unna|untun?na)\w*|\w+ (?:me|mein|main) (?:hu|hoo|hoon|hun|reh?ta|reh?ti|reh?te)\w*",
    telugu: 'వార్త|న్యూస|వాతావరణ|వెదర|వర్ష|వాన|ఎండ|చలి|ఉష్ణోగ్రత|గొడుగు|బ్రీఫ|గుడ్ మార్నింగ|శుభోదయం|నా రోజు|ఈరోజు ఎలా|లో ?(?:ఉన్నా|ఉంటున్నా|ఉంటా)|'
        'నా (?:ఊరు|సిటీ|నగరం)',
    hindi: 'खबर|समाचार|न्यूज|मौसम|वेदर|बारिश|तापमान|ठंड|गर्मी|धूप|छाता|ब्रीफ|गुड मॉर्निंग|सुप्रभात|मेरा दिन|दिन कैसा|(?:में|मे) (?:हूं|हू|रहत)|मेरा शहर',
  ),

  photo(
    'look at something with the camera, or at a photo',
    {'look_with_camera'},
    latin: r"camera|cam|photos?|pictures?|pics?|image\w*|gallery|selfie|scan\w*|look at|looking at|"
        r"see (?:this|that|what)|take a look|read (?:this|that|out this|it)|"
        r"what(?:'s| is| are) (?:this|that|these|written|in my hand)|identify|written|say on|sign|\w+ is this|"
        r"look here|my (?:notes|book)|th(?:is|at) thing|\w+ lik?ha|hand ?writ\w*|label\w*|prescription\w*|bill|"
        r"notice|receipt|solve (?:this|it)|in front of me|medicine|idh?i (?:enti|emiti|yenti)|cho+d[ua]\w*|"
        r"chud[ua]\w*|chadiv\w*|ye[h]? kya|dekh\w*|tasve+r|padh\w*",
    telugu: 'ఫోటో|కెమెరా|గ్యాలరీ|బొమ్మ|ఇది ఏమిటి|ఇది ఏంటి|ఇదేంటి|ఇదేమిటి|చూసి|చూడు|చదివి|చదువు|స్కాన|ప్రిస్క్రి|బిల్లు|రాసుం|రాసి ఉం',
    hindi: 'फोटो|तस्वीर|कैमरा|गैलरी|(?:ये|यह) क्या|देख|पढ|पर्ची|स्कैन|बिल|दवा|लिखा',
  ),

  protocols(
    'save, list or delete Protocols (named routines)',
    {'save_protocol', 'list_protocols', 'delete_protocol'},
    latin: r"prot[oa] ?c[oa]l+\w*|routine\w*|modes?|macro\w*|shortcut\w*|when ?ever i|when i say|if i say|"
        r"every ?time i|save (?:this|that|it|these) as|steps|jab (?:bhi )?ma?in|\w*annapp?udu",
    telugu: 'ప్రోటోకాల|ప్రొటోకాల|ప్రోటోకోల|రొటీన|మోడ్|అన్నప్పుడ|అంటే.*(?:చెయ్|చేయ)',
    hindi: 'प्रोटोकॉल|प्रोटोकोल|रूटीन|मोड|जब भी|जब मैं',
  ),

  screen(
    "Karen's icon over other apps, the phone's assistant app",
    {'screen_icon', 'phone_assistant'},
    latin: r"screen\w*|scream|icon\w*|bubble\w*|floating|overlay|on top|assist[ae]nt\w*|gemini|gem ?in ?eye|"
        r"long ?press\w*|(?:home|power) button|corner|(?:want|bring|put) \w+ back|hide yourself|stay here",
    telugu: 'స్క్రీన|ఐకాన|ఐకన|అసిస్టెంట|జెమిని|జెమినీ',
    hindi: 'स्क्रीन|आइकन|आइकॉन|असिस्टेंट|जेमिनी|जेमिनि|जैमिनी',
  ),

  chats(
    'the saved Chats with you: search, new, open, delete',
    {'chats'},
    latin: r"chats?|chart|conversations?|earlier|before|last time|last question|yesterday|"
        r"(?:change|new) (?:the )?topic|previous\w*|history|(?:start|begin) (?:over|fresh|again)|"
        r"we (?:talk\w*|sp[eo]ke?|discuss\w*|were)|did (?:i|you|we) (?:ask|say|tell|talk)\w*|"
        r"(?:i|you) (?:asked|said|told)|already ask\w*|i was asking|inthaku ?mundu|intaku ?mundu|ninna|adig\w*|"
        r"peh?le|kal|pu+ch\w*|poocha|ba+t (?:ki|hui|kar)\w*|ba+tch\w*",
    telugu: 'చాట్|సంభాషణ|ఇంతకు ?ముందు|ఇంతక ముందు|నిన్న|అడిగా|అడిగి|మాట్లాడ',
    hindi: 'चैट|बातचीत|पहले|कल|पूछा|बात की|बात हुई|बातें',
  ),

  /// Also brings the facts about who answered: see BrainTools.facts.
  brain(
    'which Brain (AI) you are and why it changed, changing it, what you spent today',
    {'choose_brain'},
    latin: r"brains?|(?:which|what|whose|your|switch|change|use|using|another|better|free|paid) (?:\w+ )?"
        r"(?:brian|bran|models?|ai|llm)|(?:free|paid) (?:one|version)|groq|grok|grock|crock|open ?router|haiku|claude|"
        r"gemma|(?:are|is) you \w*gemini|smart ?mi(?:x|cks|cs)|chat ?gpt|gpt|open ?ai|(?:run|running|powered|based) (?:on|by)|"
        r"powers you|why (?:did|do|have|are|were) you (?:\w+ )?(?:chang\w*|switch\w*|shift\w*|mov\w*)|"
        r"why (?:the|this) (?:change|switch)|(?:you|you've|karen|we) (?:\w+ ){0,2}(?:spen[dt]|cost)|"
        r"(?:money|rupees|paise|credit) (?:did|do|have|has) you|spen[dt]\w* (?:\w+ ){0,3}(?:ai|by you)|your (?:\w+ )?(?:spending|"
        r"cost|limit)|(?:ne+ku|ne+|nuvvu|tum(?:ne|hara)?|aapne) (?:\w+ ){0,4}(?:kharch\w*|karch\w*)",
    telugu: 'బ్రెయిన|బ్రైన|గ్రోక|గ్రాక|స్మార్ట్ ?మిక్స|ఏఐ మోడల|క్లాడ|హైకూ|ఓపెన్ ?రౌటర|(?:నువ్వు|నీకు|నీ).*ఖర్చు',
    hindi: 'ब्रेन|ग्रोक|ग्रॉक|स्मार्ट ?मिक्स|एआई मॉडल|क्लॉड|हाइकू|ओपन ?राउटर|(?:तुम|आप).*खर्च',
  ),

  /// The laptop's own tools, which it sends itself: see PcBridge.
  laptop(
    "everything on the user's laptop",
    {},
    latin: r"lap ?top\w*|lab ?top\w*|pc|computer\w*|desktop\w*|windows|"
        r"(?:my|the|this|down|lock|restart|on|off) system",
    telugu: 'ల్యాప్ ?టాప|లాప్ ?టాప|కంప్యూటర|డెస్క్టాప',
    hindi: 'लैपटॉप|लेपटॉप|लैप टॉप|कंप्यूटर|कम्प्यूटर|पीसी|डेस्कटॉप',
  );

  /// What it is for, as the Brain reads it in [moreTools].
  final String about;
  final Set<String> tools;

  /// What people say for it. [latin] is matched as whole words in English, misheard English, and Telugu and Hindi
  /// written in Latin letters; the scripts anywhere, because their endings are joined to the word.
  final String latin, telugu, hindi;

  const ToolGroup(this.about, this.tools, {this.latin = '', this.telugu = '', this.hindi = ''});

  static final _words = {
    for (final g in values)
      if (g != core) g: RegExp(_plain('(?<![a-z0-9])(?:${g.latin})(?![a-z0-9])|${g.telugu}|${g.hindi}'), unicode: true),
  };

  bool isIn(String text) => _words[this]?.hasMatch(_plain(text.toLowerCase())) ?? false;

  static Set<ToolGroup> named(String text) => {for (final g in values) if (g.isIn(text)) g};

  static ToolGroup? of(String tool) => values.where((g) => g.tools.contains(tool)).firstOrNull;

  /// The groups of the tools that a tool's [result] tells the Brain to use next.
  static Set<ToolGroup> mentionedIn(String result) =>
      {for (final m in _toolName.allMatches(result)) ?of(m.group(0)!)};
  static final _toolName = RegExp(r'[a-z]+(?:_[a-z]+)+');

  /// The letters that are written in two ways, or not at all, made the same.
  static String _plain(String s) => s
      .replaceAll('’', "'")
      .replaceAll(RegExp('[\u200b-\u200d\u093c\ufeff]'), '')
      .replaceAll('\u0901', '\u0902')
      .replaceAllMapped(RegExp('[\u0958-\u095f]'), (m) => _nukta[m.group(0)]!);
  static const _nukta = {
    '\u0958': 'क', '\u0959': 'ख', '\u095a': 'ग', '\u095b': 'ज', '\u095c': 'ड', '\u095d': 'ढ', '\u095e': 'फ', '\u095f': 'य', //
  };
}

/// Everything but the laptop's tools, which have to be fetched from it.
final everyGroup = {...ToolGroup.values}..remove(ToolGroup.laptop);

/// The groups for [text], given the [earlier] turns of the Chat and which groups each of them [used].
Set<ToolGroup> groupsFor(String text, List<Turn> earlier, Set<ToolGroup> Function(Turn) used) {
  final own = ToolGroup.named(text);
  final last = earlier.lastOrNull;
  final answering = last != null && (last.forBrain.contains('?') || _yesOrNo.hasMatch(text));
  if (own.isNotEmpty && !answering) return {ToolGroup.core, ...own};

  // an answer to Karen, or something that goes on from before
  final carried = {
    if (last != null) ...used(last),
    if (answering) ...ToolGroup.named(last.forBrain),
    for (final t in earlier.skip(earlier.length > 2 ? earlier.length - 2 : 0)) ...ToolGroup.named(t.you),
  }..remove(ToolGroup.laptop); // the Brain class decides about the laptop
  final goesOn = _yesOrNo.hasMatch(text) || (carried.isNotEmpty && _goesOn.hasMatch(text));
  final talk = _justTalk.hasMatch(text) && !_aboutThem.hasMatch(text.replaceAll(_toHer, ''));
  if (own.isEmpty && !talk && !goesOn) return everyGroup;
  return {ToolGroup.core, ...own, ...carried};
}

/// Whether [text] is about Karen's own Brain and nothing else, which the facts answer: "which Brain are you using",
/// "stay on Groq". Not "what is Claude Haiku", or anything that also asks about the world.
bool onlyAboutHerBrain(String text) {
  final named = ToolGroup.named(text);
  return named.length == 1 &&
      named.single == ToolGroup.brain &&
      !_aboutTheWorld.hasMatch(text) &&
      _aboutHer.hasMatch(text.replaceAll(_toHer, ''));
}

final _aboutHer = RegExp(
    r"\b(?:you|you're|you've|your|nuvvu|nee|tum|tumne|aap)\b|నువ్వు|నీ|तुम|आप|"
    r'^\W*(?:karen\W+)?(?:please )?(?:use|stay|switch|change|go back)\b|\b(?:can|could) you (?:please )?(?:use|switch|change)\b',
    caseSensitive: false);
final _aboutTheWorld = RegExp(
    r'\b(?:search|google|look up|find|news|latest|released?|heard?|best|better|than|versus|vs|compar\w*|and (?:who|what|when|where|'
    r'how))\b',
    caseSensitive: false);

/// The groups for the [steps] of a Protocol.
Set<ToolGroup> groupsForSteps(Iterable<String> steps) =>
    {for (final s in steps) ...groupsFor(s, const [], (_) => const {})};

final _yesOrNo = RegExp(
    r'^\W*(?:yes|yeah|yep|yup|ya|ok|okay|sure|no|nope|cancel|later|never|not now|do it|go ahead|please\W*$|'
    r'correct|right|'
    r'avunu|sare|vaddu|kaadu|kadu|ledu|haan?|ha|ji|theek|thik|nahi+|mat)\b|'
    r'^\W*(?:అవును|సరే|ఓకే|వద్దు|కాదు|లేదు|తర్వాత|हा[ंँ]|जी|ठीक|ओके|नही|मत|बाद में)',
    caseSensitive: false);

/// Words that only make sense with what was said before.
final _goesOn = RegExp(
    '${_yesOrNo.pattern}|'
    r'\b(?:it|that|this|those|these|them|one|first|second|third|other|another|same|again|instead|also|more|next|'
    r'change|make)\b|'
    r'^\W*\d+\W*$|\b(?:adi|adhi|idi|idhi|malli|inkoti|inko|rendo|modati|wo|woh|vo|ye|yeh|wahi|phir|fir|dusra|'
    r'doosra|pehla|aur)\b|'
    r'అది|ఇది|మళ్ళీ|మళ్లీ|ఇంకో|రెండో|మొదటి|वो|वह|यह|ये|वही|फिर|दूसरा|पहला|और',
    caseSensitive: false);

/// Questions and small talk, which need no tool or only the core ones.
final _justTalk = RegExp(
    '${_yesOrNo.pattern}|'
    r"\b(?:what|what's|whats|who|who's|whose|whom|when|where|why|how|which|explain|define|meaning|means|"
    r"difference|translate|"
    r"joke|story|poem|song|riddle|essay|code|program|function|script|solve|calculate|summari[sz]e|give me (?:an?|"
    r"some)|example|"
    r"thanks?|thank you|sorry|bye|good (?:night|evening|afternoon)|great|nice|cool|super|wow|stop|nothing|never ?mind|"
    r"tell me|teach|help me|remember|forget|price|cost|rate|score|capital|convert|largest|highest|full form|"
    r"synonyms?|list of|formula|types of|compare|versus|vs|recipe|gu?r?thunch\w*|marchi\w*|yaad rakh\w*|"
    r"bhu?oo?l ja\w*|talk|bored|sad|happy|tired|i feel|i am|i'm|continue|go on|more|"
    r"enti|emiti|yenti|ante|evar\w*|ekkad\w*|eppud\w*|enduk\w*|yela|ela|entha|enta|kya|kaun|kahan|kab|kyu?n|kyon|"
    r"kaise|kitn\w*|"
    r"matlab|samjha\w*|dhanyava+d\w*|shukriya)\b|"
    r"^\W*(?:is|are|was|were|does|did|do you|has|have you|will|am i|should i)\b|"
    'ఏమిటి|ఏంటి|ఏమి|ఏం|ఎవర|ఎక్కడ|ఎప్పుడ|ఎందుకు|ఎలా|ఎంత|ఏది|అంటే|వివరించ|జోక|కథ|ధన్యవాద|థాంక్|గుర్తుంచ|'
    'గుర్తు పెట్టు|మర్చిపో|మరచిపో|మరిచిపో|'
    'क्या|कौन|कहा|कब|क्यो|कैसे|कैसा|कितन|मतलब|समझा|चुटकुला|कहानी|धन्यवाद|शुक्रिया|थैंक|याद रख|भूल',
    caseSensitive: false);

/// A question about the user or Karen, not about the world: "what did I miss" may need any tool.
final _aboutThem = RegExp(
    r"\b(?:i|i'm|i've|my|mine|me|we|our|you|you're|your|here|now|naa?|na+ku|nannu|nuvvu|nee|mera|meri|mere|mujhe|"
    r"tum|aap)\b|"
    r'(?:^|\s)(?:నా|నాకు|నన్ను|నువ్వు|నీ|మన|मेरा|मेरी|मेरे|मुझे|मैं|तुम|आप)(?=\s|$)',
    caseSensitive: false);
final _toHer = RegExp(
    r"\b(?:tell|give|teach|help|show|explain (?:it )?to|let) me\b|\b(?:can|could|will|would|"
    r"do) you (?:please )?(?:tell|explain|teach|give|help|show|know|think|like)(?: me)?\b|"
    r"\b(?:how|who|what) are you\b|\bthank you\b|\bhow (?:do|can|to) i (?:make|cook|learn|write|say|solve|become|"
    r"prepare)\b|\bsee you\b|\bi(?: am|'m) (?:\w+ )?(?:sad|happy|bored|tired|fine|good|okay|sorry)\b|\bi feel\b|"
    r"\b(?:naku|mujhe) (?:joke|katha|kahani|cheppu|batao)\b|"
    r".*\b(?:remember|forget|yaad rakh\w*|gu?r?thunch\w*|marchi\w*|bhu?oo?l ja\w*)\b.*|"
    '.*(?:గుర్తుంచ|గుర్తు పెట్టు|మర్చిపో|మరచిపో|మరిచిపో|याद रख|भूल).*',
    caseSensitive: false);

/// How the Brain gets a group that wasn't sent. The same with every question.
abstract final class MoreTools {
  static const name = 'more_tools';
  static final _groups = [for (final g in ToolGroup.values) if (g != ToolGroup.core) g];

  static final tool = {
    'type': 'function',
    'function': {
      'name': name,
      'description': 'You have more tools than you see here. Call this first when you need one that is missing, and never tell '
          'the user you can\'t do something in this list: ${_groups.map((g) => '${g.name}: ${g.about}').join('; ')}.',
      'parameters': {
        'type': 'object',
        'properties': {
          'groups': {
            'type': 'array',
            'items': {'type': 'string', 'enum': [for (final g in _groups) g.name]},
          },
        },
        'required': ['groups'],
      },
    },
  };

  /// The groups asked for in [args]; the Brain may also write one as plain text, or name a tool.
  static Set<ToolGroup> asked(Map<String, dynamic> args) {
    final said = '${args['groups'] ?? args.values.join(' ')}'.toLowerCase();
    return {for (final g in _groups) if (RegExp('\\b${g.name}\\b').hasMatch(said)) g, ...ToolGroup.mentionedIn(said)}
      ..remove(ToolGroup.core);
  }
}

/// The definitions of the tools in [groups], always in the same order: what comes first and stays the same doesn't
/// count towards Groq's limits.
List<Map<String, dynamic>> toolsOf(Set<ToolGroup> groups) => [
      ..._defs[ToolGroup.core]!,
      MoreTools.tool,
      for (final g in ToolGroup.values)
        if (g != ToolGroup.core && groups.contains(g)) ..._defs[g]!,
    ];

final _defs = {
  for (final g in ToolGroup.values) g: [for (final t in phoneTools) if (g.tools.contains(t['function']['name'])) t],
};
