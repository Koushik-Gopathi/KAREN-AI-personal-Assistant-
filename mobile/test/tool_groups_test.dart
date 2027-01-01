// Which tools go to the Brain with a question: few enough that ordinary questions stay small, and never so few
// that something Karen can do is out of reach.
import 'dart:convert';
import 'dart:io';

import 'package:anvi/brain.dart';
import 'package:anvi/chats.dart';
import 'package:anvi/diag.dart';
import 'package:anvi/people.dart';
import 'package:anvi/planner.dart';
import 'package:anvi/planner_tools.dart';
import 'package:anvi/screen.dart';
import 'package:anvi/store.dart';
import 'package:anvi/tool_groups.dart';
import 'package:anvi/tools.dart';
import 'package:anvi/triage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scripted_brain.dart';

/// What people say for each tool. In this order: English, casual, or misheard by the speech service; Telugu and
/// Hindi in their own scripts; both in Latin letters.
const typical = <String, List<String>>{
  'web_search': [
    'who won the match yesterday', 'whats the gold rate today', 'price of iphone in india', //
    'భారత ప్రధాని ఎవరు', 'आज सोने का भाव क्या है', 'petrol dhara entha', 'aaj petrol ka rate kya hai',
  ],
  'remember': [
    "remember that my sister's name is Kavya", 'my locker code word is mango, remember it', //
    'నా చెల్లి పేరు కావ్య, గుర్తుంచుకో', 'याद रखो मेरी गाड़ी नीली है', 'gurthunchuko naa blood group O positive',
    'yaad rakhna meri gaadi neeli hai',
  ],
  'forget': ['forget that my car is blue', 'అది మర్చిపో', 'वो बात भूल जाओ', 'adi marchipo', 'woh baat bhool jao'],
  'run_protocol': ['study mode', 'start my night routine', 'స్టడీ మోడ్ మొదలుపెట్టు', 'स्टडी मोड शुरू करो', 'study mode start chey'],
  'call_number': [
    'call Amma', 'give dad a ring', 'karen can you phone Ravi', 'cole Nandan', 'dial 9876543210', 'cal my brother', //
    'అమ్మకు కాల్ చెయ్', 'నాన్నకి ఫోన్ చెయ్యి', 'मम्मी को फोन लगाओ', 'पापा को कॉल करो', 'amma ki call chey',
    'nanna ki phone cheyyi', 'mummy ko phone lagao',
  ],
  'send_sms': [
    'text Ravi that I am late', "send an sms to dad saying I've reached", 'shoot Ravi a text', 'let Kavya know I am coming', //
    'రవికి ఎస్ఎంఎస్ పంపు', 'रवि को एसएमएस भेजो', 'Ravi ki sms pampu', 'Ravi ko sms bhejo',
  ],
  'whatsapp_message': [
    'whatsapp Arjun good morning', "what's up Arjun that I'm late", 'send hi to Nandan', 'tell Rahul the class is cancelled', //
    'massage Priya happy birthday', 'reply to my friend', 'అర్జున్‌కి వాట్సాప్ లో హాయ్ పంపు', 'నందన్‌కి వస్తున్నానని చెప్పు',
    'अर्जुन को व्हाट्सएप पर हाय भेजो', 'राहुल को बोलो मैं आ रहा हूँ', 'Arjun ki whatsapp lo hi pampu', 'Nandan ki vastunna ani cheppu',
    'Rahul ko bolo main aa raha hoon', 'Arjun ko message bhejo',
  ],
  'find_contact': [
    "what's Ravi's number", 'do I have a contact called Suresh', 'find the plumbers phone number', //
    'రవి నంబర్ ఏంటి', 'रवि का नंबर क्या है', 'Ravi number enti', 'Ravi ka number kya hai',
  ],
  'who_is': [
    'Amma is Lakshmi', 'Nandan is someone else now', 'forget who Nandan is', 'by Amma I mean Lakshmi', 'when I say Amma call Lakshmi', //
    'అమ్మ అంటే లక్ష్మి', 'నందన్ ఇప్పుడు వేరే వాడు', 'अम्मा मतलब लक्ष्मी', 'नंदन अब कोई और है', 'amma ante Lakshmi', 'amma matlab Lakshmi',
  ],
  'read_notifications': [
    'read my notifications', 'any new messages', 'did Arjun text me', 'what did mom say on whatsapp', 'anything unread', //
    'read out my notification', 'check my mail', 'నా నోటిఫికేషన్లు చదువు', 'కొత్త మెసేజ్‌లు ఏమైనా వచ్చాయా', 'मेरे नोटिफिकेशन पढ़ो',
    'कोई नया मैसेज आया क्या', 'notifications chaduvu', 'kotha messages vachaya', 'mera notification padho', 'koi naya message aaya',
  ],
  'choose_chat': [
    'watch the CSE-B class group', 'watch emails from amrita.edu', 'keep an eye on the project group', 'start reading the family group', //
    'క్లాస్ గ్రూప్‌ని గమనించు', 'क्लास ग्रुप पर नज़र रखो', 'class group ni chustu undu', 'class group pe nazar rakho',
  ],
  'unchoose_chat': [
    'stop watching College memes', 'stop reading the family group', 'dont follow the CSE group anymore', //
    'ఆ గ్రూప్ చూడటం ఆపు', 'ग्रुप पढ़ना बंद करो', 'aa group chudadam aapu', 'group padhna band karo',
  ],
  'chosen_chats': [
    'which chats are you watching', 'whose emails do you follow', 'what groups are you reading', //
    'నువ్వు ఏ గ్రూప్స్ చూస్తున్నావ్', 'तुम कौन से ग्रुप देखते हो', 'nuvvu e groups chustunnav', 'kaun se group dekhti ho',
  ],
  'set_my_names': [
    'my name is Koushik', 'in groups they call me KG', 'my nickname is Kittu', 'నా పేరు కౌశిక్', 'मेरा नाम कौशिक है', //
    'naa peru Koushik', 'mera naam Koushik hai',
  ],
  'forget_messages': [
    'forget my messages', 'delete all the messages you kept', 'erase my emails', 'నా మెసేజ్‌లు మర్చిపో', 'मेरे मैसेज भूल जाओ', //
    'naa messages marchipo', 'mere message delete karo',
  ],
  'offers_waiting': [
    'anything for me', 'any thing for me?', 'what can you do for me', 'do you have any suggestions', 'anything 4 me', //
    'నా కోసం ఏమైనా ఉందా', 'मेरे लिए कुछ है क्या', 'naa kosam emaina unda', 'mere liye kuch hai',
  ],
  'answer_offer': ['yes to the first offer', 'take the study plan offer', 'say later to that offer', 'ఆ ఆఫర్‌కి సరే చెప్పు', 'उस ऑफर को हाँ बोलो'],
  'never_offers': [
    'what do you never offer', 'start offering study plans again', 'never remind me about fees again', 'ఏ ఆఫర్లు ఇవ్వవు', //
    'कौन से ऑफर नहीं देती',
  ],
  'add_deadline': [
    'I have a DBMS exam on Friday', 'my OS record is due on the 20th', 'assignment submission tomorrow night', //
    'note that the exam fee has to be paid by monday', 'శుక్రవారం నాకు డీబీఎంఎస్ పరీక్ష ఉంది', 'రేపు అసైన్‌మెంట్ ఇవ్వాలి',
    'शुक्रवार को मेरी परीक्षा है', 'कल असाइनमेंट जमा करना है', 'Friday naku exam undi', 'Friday ko mera exam hai',
  ],
  'deadline_done': [
    'I submitted the OS record', 'finished my DBMS assignment', 'I paid the exam fees', 'ఓఎస్ రికార్డ్ సబ్మిట్ చేశాను', //
    'मैंने असाइनमेंट जमा कर दिया', 'OS record submit chesanu', 'maine assignment submit kar diya',
  ],
  'whats_due': [
    "what's due this week", "what's dew", 'any deadlines coming up', 'whats do tomorrow', 'what exams do I have', //
    'ఈ వారం ఏ డెడ్‌లైన్లు ఉన్నాయి', 'इस हफ्ते कौन सी डेडलाइन है', 'ee vaaram deadlines enti', 'is hafte kya deadline hai',
  ],
  'change_deadline': [
    'the DBMS exam moved to Monday', 'exam got postponed', 'delete the OS record deadline', 'పరీక్ష వాయిదా పడింది', //
    'परीक्षा सोमवार को हो गई', 'exam Monday ki marindi', 'exam ab Monday ko hai',
  ],
  'deadline_info': [
    'when was the DBMS exam', 'when is my fee due', 'డీబీఎంఎస్ పరీక్ష ఎప్పుడు', 'मेरी परीक्षा कब है', 'DBMS exam eppudu', //
    'mera exam kab hai',
  ],
  'set_alarm': [
    'set an alarm for 6', 'wake me up at 6 30', 'set a lamb for 6', 'wake me at six tomorrow', 'remind me at 5 pm', //
    'ఆరు గంటలకు అలారం పెట్టు', 'పొద్దున ఆరింటికి నన్ను లేపు', 'सुबह 6 बजे का अलार्म लगाओ', 'मुझे 6 बजे उठा देना',
    'aaru gantalaki alarm pettu', 'poddunne lepu', '6 baje ka alarm lagao', 'subah 6 baje jaga dena',
  ],
  'set_timer': [
    'set a timer for 10 minutes', 'ten minute timer', 'count down from 30 seconds', '10 నిమిషాల టైమర్ పెట్టు', //
    'दस मिनट का टाइमर लगाओ', '10 nimishala timer pettu', '10 minute ka timer lagao',
  ],
  'calendar_events': [
    "what's on my calendar", 'am I free tomorrow', 'any meetings today', 'check my calender', 'what do I have tomorrow', //
    'రేపు నా క్యాలెండర్‌లో ఏముంది', 'आज मेरी कोई मीटिंग है क्या', 'repu meetings unnaya', 'kal meri meeting hai kya',
  ],
  'add_calendar_event': [
    'add a meeting with Ravi at 4', 'put the dentist appointment on my calendar', 'schedule a call for monday 3 pm', //
    'రేపు నాలుగింటికి మీటింగ్ పెట్టు', 'कल चार बजे मीटिंग जोड़ो', 'repu meeting add chey', 'kal meeting daal do calendar me',
  ],
  'flashlight': [
    'turn on the flashlight', 'torch on', 'flash light off', 'flesh light on', 'switch off the light', 'టార్చ్ ఆన్ చెయ్', //
    'లైట్ వెయ్యి', 'टॉर्च जलाओ', 'फ्लैशलाइट बंद करो', 'torch veyyi', 'torch jalao', 'batti bujhao',
  ],
  'phone_volume': [
    'turn it up', 'volume 50', 'make it louder', 'mute the phone', 'put the sound down', 'సౌండ్ పెంచు', 'వాల్యూమ్ తగ్గించు', //
    'आवाज़ कम करो', 'वॉल्यूम बढ़ाओ', 'sound penchu', 'volume tagginchu', 'awaaz badhao', 'volume kam karo',
  ],
  'battery_status': [
    'how much battery is left', 'is my phone charging', 'battery percentage', 'బ్యాటరీ ఎంత ఉంది', 'बैटरी कितनी है', //
    'battery entha undi', 'battery kitni hai', 'how much charge do I have',
  ],
  'background_listening': [
    'keep listening in the background', 'stop listening when the screen is off', 'బ్యాక్‌గ్రౌండ్‌లో వింటూ ఉండు', //
    'बैकग्राउंड में सुनते रहो', 'background lo vintu undu', 'background mein sunte raho',
  ],
  'choose_brain': [
    'which brain are you using', 'use smart mix', 'stay on Groq', 'why did you change your brain', 'which AI are you',
    'why did you switch', 'are you ChatGPT', 'use the paid one', 'go back to the free one', 'stay on grok', 'use Claude', //
    'what model are you running on', 'which brian are you using', 'change your brain to Haiku',
    'నువ్వు ఏ బ్రెయిన్ వాడుతున్నావు', 'స్మార్ట్ మిక్స్ వాడు', 'तुम कौन सा ब्रेन इस्तेमाल कर रही हो', 'ग्रोक पर रहो',
    'ye brain vaadutunnav', 'kaun sa brain use kar rahi ho', 'smart mix pe jao',
    'how much did you spend today', 'how much money have you spent', 'what do you cost me', 'నువ్వు ఈరోజు ఎంత ఖర్చు చేశావు',
    'तुमने आज कितना खर्च किया', 'nuvvu eeroju entha kharchu chesav', 'tumne aaj kitna kharch kiya',
  ],
  'open_phone_settings': [
    'open wifi settings', 'turn on bluetooth', 'turn off why fi', 'switch on mobile data', 'increase the brightness', 'hotspot on', //
    'వైఫై ఆన్ చెయ్', 'బ్లూటూత్ సెట్టింగ్స్ తెరువు', 'वाईफाई चालू करो', 'ब्लूटूथ बंद करो', 'wifi on chey', 'wifi chalu karo',
  ],
  'speed_test': [
    'run a speed test', 'how fast is my internet', 'why is the net so slow', 'check wifi speed', 'నెట్ స్పీడ్ చెక్ చెయ్', //
    'इंटरनेट स्पीड चेक करो', 'net speed entha undi', 'internet ki speed check karo',
  ],
  'open_phone_app': [
    'open Instagram', 'play some music on Spotify', 'launch you tube', 'start the camera', 'open whats app', 'యూట్యూబ్ తెరువు', //
    'ఇన్‌స్టాగ్రామ్ ఓపెన్ చెయ్', 'यूट्यूब खोलो', 'इंस्टाग्राम चलाओ', 'youtube open chey', 'youtube kholo', 'gaana chalao', 'paata veyyi',
  ],
  'open_link': [
    'open flutter.dev', 'open the amrita website', 'go to amazon dot in', 'search google for shoes', 'వెబ్‌సైట్ ఓపెన్ చెయ్', //
    'वेबसाइट खोलो', 'amazon site open chey', 'amazon ki site kholo',
  ],
  'navigate_to': [
    'take me to the railway station', 'directions to Coimbatore', 'how do I get to the airport', 'navigate home', //
    'show the way to the beach', 'స్టేషన్‌కి దారి చూపించు', 'स्टेशन का रास्ता दिखाओ', 'station ki daari chupinchu', 'station ka rasta dikhao',
    'mujhe airport le chalo',
  ],
  'get_news': [
    'what is the news', "today's headlines", "what's happening in the world", 'ఈరోజు వార్తలు', 'आज की खबर सुनाओ', //
    'eeroju vaarthalu cheppu', 'aaj ki khabar', 'cricket news',
  ],
  'get_weather': [
    'how is the weather', 'will it rain today', 'do I need an umbrella', 'whether in Hyderabad', 'is it hot outside', //
    'ఈరోజు వాతావరణం ఎలా ఉంది', 'వర్షం పడుతుందా', 'आज मौसम कैसा है', 'बारिश होगी क्या', 'vatavaranam ela undi', 'aaj mausam kaisa hai',
  ],
  'set_city': [
    "I'm in Hyderabad", 'no, I live in Vizag', 'i am now in Chennai', 'my city is Vellore', 'we moved to Pune, I stay in Pune now', //
    'నేను హైదరాబాద్‌లో ఉన్నాను', 'मैं दिल्ली में हूँ', 'nenu Hyderabad lo unnanu', 'main Delhi mein hoon', 'main Pune me rehta hu',
  ],
  'daily_briefing': [
    'good morning', 'brief me', "what's my day like", 'గుడ్ మార్నింగ్', 'नमस्ते, मेरा दिन कैसा है', 'aaj mera din kaisa hai',
  ],
  'look_with_camera': [
    'look at this', 'read this bill', 'what is this in my hand', 'solve this question from the photo', 'can you see this', //
    'ఇది ఏంటి చూడు', 'ఈ బిల్లు చదువు', 'यह क्या है देखो', 'फोटो देखकर बताओ', 'idi enti chudu', 'ye kya hai dekho',
  ],
  'save_protocol': [
    'save that as study mode', 'create a protocol called night mode', 'whenever I say goodnight, turn on the torch', //
    'నేను గుడ్ నైట్ అన్నప్పుడు లైట్ ఆపు', 'जब भी मैं गुड नाइट बोलूं, लाइट बंद करो', 'jab bhi main good night bolu light band karo',
  ],
  'list_protocols': ['what protocols do I have', 'list my routines', 'నా ప్రోటోకాల్స్ ఏంటి', 'मेरे प्रोटोकॉल बताओ', 'naa protocols enti'],
  'delete_protocol': [
    'delete the study mode protocol', 'remove my night routine', 'ఆ ప్రోటోకాల్ తీసెయ్', 'स्टडी मोड हटा दो', 'study mode protocol delete chey',
  ],
  'screen_icon': [
    'stay on screen', 'leave my screen', 'let me read the screen', 'show your icon', 'స్క్రీన్ మీద ఉండు', 'स्क्रीन पर रहो', //
    'screen meeda undu', 'screen par raho',
  ],
  'phone_assistant': [
    "be my phone's assistant", 'go back to Gemini', 'which assistant is my phone using', 'నా ఫోన్ అసిస్టెంట్‌గా ఉండు', //
    'मेरे फोन की असिस्टेंट बनो', 'malli Gemini pettu', 'Gemini wapas lagao',
  ],
  'chats': [
    'what did I ask before', 'start a new chat', 'open my chat about volcanoes', 'did we talk about normalisation', //
    'delete this conversation', 'ఇంతకు ముందు ఏం అడిగాను', 'కొత్త చాట్ మొదలుపెట్టు', 'मैंने पहले क्या पूछा था', 'नई चैट शुरू करो',
    'inthaku mundu em adiganu', 'maine pehle kya poocha tha', 'new chat start chey',
  ],
};

/// The same tools asked for in other ways: shorter, vaguer, and with more mistakes.
const alsoSaid = <String, List<String>>{
  'call_number': [
    'get my mom on the line', 'can you connect me to Ravi', 'speak to dad', 'kall nandan', 'Nandan ko call',
    'అన్నయ్యకి కాల్ కలుపు', 'भैया से बात कराओ', 'phone cheyyava amma ki', 'I want to talk to Ravi',
    'call back the last number', 'redial', 'Nandan sai ki call kottu', 'can you reach Suresh for me',
    'get Ravi on phone', 'make a call', 'video call amma', 'నందన్‌తో మాట్లాడాలి', 'पापा से बात करनी है', 'col amma',
    'cold Nandan',
  ],
  'whatsapp_message': [
    'drop a line to Arjun saying hi', 'ping Rahul that I am here', 'msg nandan im late',
    'whats app kavya where are you', 'forward this to Ravi', 'wish Kavya a happy birthday', 'hi to nandan',
    'inform sir that I am sick', 'కావ్యకి హ్యాపీ బర్త్‌డే చెప్పు', 'कव्या को जन्मदिन की बधाई दो',
    'voice app Nandan hello', 'tell my mom', 'ravi ki cheppava', 'text amma', 'write to Arjun that I am coming',
    'update Ravi about the meeting', 'let my friend know I will be there by 5', 'say sorry to Kavya',
    'ask Ravi if he is coming', 'tell her I reached', 'Arjun ku nenu ravatledu ani cheppu',
    'तुम राहुल को बता दो मैं लेट हूँ', 'send my location to amma', 'respond to him', 'whatsup nandan hi',
    'share this with Arjun', 'Send him good night', 'mention to dad that I need money',
    'రవికి నేను రాను అని మెసేజ్ పెట్టు',
  ],
  'read_notifications': [
    'what did I miss', 'who messaged me', 'anything new on whatsapp', 'any new mail', 'did anyone text',
    'who wrote to me', 'read what Arjun sent', 'has amma replied', 'ఎవరు మెసేజ్ చేశారు', 'ఎవరైనా మెసేజ్ పంపారా',
    'किसने मैसेज किया', 'evaru message chesaru', 'kisne message kiya', 'what is Arjun saying',
    'read out the last whatsapp', 'nobody pinged me?', 'any updates', 'కొత్తగా ఏమైనా వచ్చిందా',
    'is there anything from amma', 'whats new', 'any message from the placement cell', 'did I get any mail',
    'what is in my inbox', 'show me what came', 'ఏం మెసేజ్‌లు వచ్చాయి', 'नया क्या आया', 'amma emaina pampinda',
    'kya bola Rahul ne', 'what does the class group say', 'check whatsapp',
  ],
  'set_alarm': [
    'get me up at 5', 'alarm at seven', 'I need to be up by 6', 'a larm for 7', 'allarm for 6',
    'set alarm for tomorrow morning', 'రేపు ఉదయం ఐదింటికి లేపు', 'कल सुबह जल्दी उठाना', 'kal subah uthana',
    'remind me to drink water in an hour', 'cancel my alarm', 'wake up call at 6', 'please wake me',
    'five thirty alarm', 'wake me when it is 7', 'set it for 8 am', 'I have to get up early tomorrow',
    'ఉదయం ఆరుకు అలారం', 'అలారం ఆరింటికి', 'सुबह छह बजे उठाना', 'alaram 6 ki pettu', 'every morning at 6 wake me',
    'change the alarm to 7',
  ],
  'set_timer': [
    'timer five minutes', 'time ten minutes', 'remind me in 20 mins', 'tell me when 5 minutes are over',
    'ఐదు నిమిషాల తర్వాత చెప్పు', 'पाँच मिनट बाद बताना', 'start a countdown', 'boil eggs 8 minutes',
    'half an hour timer', 'pomodoro 25 minutes', 'పది నిమిషాలు టైమర్',
  ],
  'calendar_events': [
    'do I have anything today', 'whats my schedule', 'what is my plan for tomorrow', 'am I busy on friday',
    'ఈరోజు నా ప్రోగ్రామ్ ఏంటి', 'आज का शेड्यूल क्या है', 'show my appointments', 'whats next on my day',
    'what is happening this week for me', 'when is my next meeting', 'is there any function this week',
    'రేపు నాకు ఏం ఉంది', 'कल मेरा क्या प्लान है', 'repu naa plan enti', 'do I have classes today',
  ],
  'add_calendar_event': [
    'block 3 to 4 for gym', 'save the date 5 may for the wedding', 'put dinner with dad on friday',
    'book a slot at 5', 'mark 20th as holiday', 'I have a doctor visit on tuesday at 11',
    'add mom birthday on 5 may', 'note down the meeting at 4', 'trip to goa on 12th',
    'remind me on friday to buy a gift',
  ],
  'flashlight': [
    'light it up', 'its dark in here', 'put the light', 'flash on', 'turn the light on', 'లైట్ ఆన్', 'लाइट जला दो',
    'light on chey', 'light aan karo', 'torch', 'turn on the lamp', 'switch the torch off', 'flash',
    'టార్చ్ లైట్ వెయ్', 'ఫ్లాష్ ఆఫ్', 'टॉर्च ऑन', 'light aapu',
  ],
  'phone_volume': [
    'I cant hear you', 'speak louder', 'reduce the volume', 'full volume', 'volume up', 'lower it',
    'సౌండ్ తగ్గించు', 'awaz kam', 'too loud', 'sound full pettu', 'make it quiet', 'a bit lower',
    'increase the sound', 'silence', 'volume zero', 'sound ekkuva pettu', 'please speak softly', 'ధ్వని పెంచు',
    'आवाज़ तेज करो', 'unmute',
  ],
  'battery_status': [
    'how much juice is left', 'phone charge entha', 'charging enta undi', 'battery low?', 'చార్జింగ్ ఎంత',
    'कितना चार्ज है', 'how long will the battery last', 'will my phone die soon', 'battery', 'do I need to charge',
    'చార్జ్ ఎంత ఉంది', 'फोन की बैटरी', 'percentage?',
  ],
  'open_phone_settings': [
    'turn wifi off', 'connect bluetooth', 'data off', 'go to settings', 'bluetooth', 'సెట్టింగ్స్ ఓపెన్ చెయ్',
    'brightness badhao', 'net on karo', 'put the phone on silent', 'aeroplane mode on', 'wifi', 'turn off the data',
    'pair my earbuds', 'change the wallpaper settings', 'make the screen brighter', 'లొకేషన్ ఆన్ చెయ్',
    'mobile data band karo', 'disconnect bluetooth',
  ],
  'speed_test': [
    'test my internet', 'is my wifi slow', 'net slow ga undi check chey', 'check my connection',
    'how many mbps am I getting', 'internet speed', 'check net', 'is the internet working', 'download speed enti',
  ],
  'open_phone_app': [
    'open what sapp', 'play kesariya', 'put on some music', 'insta open', 'open calculator', 'go to gmail',
    'youtube', 'phonepe open', 'పాట పెట్టు', 'గానా ప్లే చెయ్', 'कोई गाना बजाओ', 'take a selfie', 'whatsapp kholo',
    'show me instagram', 'listen to arijit singh', 'camera kholo', 'launch paytm', 'I want to watch youtube',
    'play some songs', 'open the calculator', 'insta', 'snap open chey', 'start zomato', 'use google pay',
    'ఫోన్‌పే ఓపెన్', 'कैमरा खोलो', 'play a video of cats', 'music', 'swiggy open karo', 'order food on swiggy',
  ],
  'open_link': [
    'open google dot com', 'take me to the college portal', 'search shoes on amazon', 'open this link',
    'google best phones', 'open amrita.edu', 'visit the college website', 'google it', 'look up shoes on flipkart',
  ],
  'navigate_to': [
    'how far is Coimbatore', 'route to office', 'nearest petrol pump', 'drive to work', 'where is the closest ATM',
    'ఇంటికి దారి', 'घर ले चलो', 'I need to go to the hospital', 'how to go to Ettimadai',
    'bus stand ki ela vellali', 'ghar jana hai', 'location of amrita college', 'I am lost, get me home',
    'which way to the station', 'how long to reach the airport', 'find a hospital nearby', 'map to ukkadam',
    'దగ్గర్లో హాస్పిటల్', 'पास में एटीएम कहाँ है', 'take me home', 'traffic to office',
  ],
  'get_news': [
    'any breaking stories', 'what is going on in india', 'వార్తలు చెప్పు', 'ताजा समाचार', 'latest headlines',
    'sports news', 'whats trending', 'tell me the news', 'anything new in cricket', 'politics news',
    'ఏమైనా వార్తలు ఉన్నాయా', 'खबरें सुनाओ', 'news cheppu',
  ],
  'get_weather': [
    'is it raining', 'should I carry an umbrella', 'how hot is it', 'temprature today', 'వెదర్ ఎలా ఉంది',
    'vaana vastunda', 'garmi kitni hai', 'will it be cloudy', 'do I need a jacket', 'climate ela undi',
    'whats it like outside', 'sun out?', 'weather', 'how will tomorrow be, rainy?', 'is it going to pour',
    'ఎండ ఎలా ఉంది', 'बाहर ठंड है क्या', 'rain today', 'is it windy', 'can I dry clothes outside',
  ],
  'daily_briefing': [
    'good morning Karen', 'start my day', 'give me my briefing', 'breefing', 'morning update',
    'what does today look like', 'morning', 'what is on for today', 'give me a summary of the day',
    'good morning karen, what do I have today',
  ],
  'look_with_camera': [
    'what am I looking at', 'what does this label say', 'see this', 'identify this plant', 'scan this',
    'what is written here', 'ఇది చూడు', 'इसे पढ़ो', 'explain this picture', 'which medicine is this',
    'read my handwriting', 'ఇందులో ఏం రాసుంది', 'isme kya likha hai', 'whats that thing', 'look here',
    'what does it say on this board', 'translate this sign', 'check this photo', 'can you read my notes',
    'ఈ ఫోటో చూడు', 'यह फोटो देखो', 'help me solve this sum in my book', 'what flower is this', 'what is this thing',
  ],
  'choose_chat': [
    'read the CSE group for me', 'watch Arjuns messages', 'add the hostel group',
    'follow mails from placement cell', 'listen to the class group', 'observe the class group',
    'keep track of the project chat', 'start watching Arjun', 'you can read my family group',
    'keep reading the CSE group', 'also watch amma', 'read mails from my professor', 'ఫ్యామిలీ గ్రూప్ చూడు',
  ],
  'unchoose_chat': [
    'dont watch memes group', 'remove the hostel group', 'unfollow placement mails', 'stop following Arjun',
    'stop checking the class group', 'you dont need to watch the memes group', 'stop reading Arjuns chat',
    'leave the family group alone', 'stop mails from amrita',
  ],
  'offers_waiting': [
    'what have you got for me', 'anything I should know', 'what can you help me with', 'any offers',
    'you got something for me', 'what did you notice', 'ఏమైనా ఉందా నాకు', 'kuch hai mere liye',
    'any reminders for me', 'is there anything for me', 'so what do you have for me', 'any suggestion',
    'anything waiting', 'నాకేమైనా ఉందా', 'मेरे लिए कुछ', 'anything for me today',
  ],
  'add_deadline': [
    'record submission friday', 'my lab internal is on the 5th', 'project review next week', 'mids start on monday',
    'end sems from 10th', 'practical on wednesday', 'DBMS exam friday', 'fees kattali by monday',
    'ల్యాబ్ ఎగ్జామ్ శుక్రవారం', 'kal viva hai', 'the hackathon registration closes on 5th',
    'I have to submit the form tomorrow', 'seminar on thursday', 'write down that my exam is on 5th',
    'exam 20 december', 'viva tomorrow', 'submit lab record by monday', 'the project is due tuesday',
    'last date for the form is 10th', 'నాకు సోమవారం వైవా ఉంది', 'सोमवार को प्रैक्टिकल है', 'monday viva undi',
    'quiz on friday', 'CIA exam on friday', 'I need to pay the hostel fee by the 5th',
  ],
  'deadline_done': [
    'I am done with the assignment', 'record done', 'I gave the exam', 'completed the record',
    'రికార్డ్ అయిపోయింది', 'fees paid', 'assignment ho gaya', 'done with the record', 'I already submitted it',
    'assignment over', 'i wrote the exam today', 'DBMS exam complete', 'పరీక్ష రాశాను',
  ],
  'whats_due': [
    'what do I have to submit', 'upcoming exams', 'how many assignments left', 'whats pending',
    'any submissions this week', 'next exam', 'kya kya submit karna hai', 'em submit cheyali',
    'what should I finish this week', 'list my deadlines', 'what is coming up', 'my exams', 'is anything due',
    'ఈ వారం ఏం సబ్మిట్ చెయ్యాలి', 'क्या क्या बाकी है', 'what work do I have',
  ],
  'change_deadline': [
    'the submission date changed to 5th', 'push the record to friday', 'remove the DBMS exam',
    'exam is on tuesday not monday', 'record date extended to monday', 'they moved the viva',
    'make the exam date 21st', 'cancel the DBMS exam', 'deadline got extended',
  ],
  'screen_icon': [
    'stay here', 'come on top of other apps', 'remove the bubble', 'hide yourself', 'stay on my scream',
    'go away from the screen', 'float on screen', 'స్క్రీన్ మీద నుంచి వెళ్ళిపో', 'screen se hato',
    'stay on the screen karen', 'get off my screen', 'stay on top', 'remove your icon', 'స్క్రీన్ మీద నుండి తీసెయ్',
    'keep floating',
  ],
  'phone_assistant': [
    'replace gemini', 'I want google back', 'be my default assistant', 'long press should open you',
    'are you my default assistant', 'make Gemini the assistant again', 'set yourself as the assistant',
    'when I hold the power button you should come',
  ],
  'chats': [
    'what were we talking about', 'new chat', 'what was my last question', 'continue our old conversation',
    'remove this chat', 'find what you told me about sorting', 'what did you tell me about osmosis',
    'clear this chat', 'కొత్త చాట్', 'nayi chat', 'change the topic', 'start fresh',
    'go back to our chat about java', 'what did we discuss last week', 'erase this chat',
    'did I already ask you this', 'మనం ఏం మాట్లాడాం', 'हमने क्या बात की थी', 'forget this conversation',
    'open the old chat',
  ],
  'save_protocol': [
    'make a routine for sleeping', 'remember this as gym mode', 'when I say bye, mute the phone',
    'create study mode', 'teach you a new routine', 'make a mode called sleep',
    'when I say home time, message amma', 'set up a routine', 'save these steps', 'kotha mode create chey',
  ],
  'list_protocols': [
    'what routines are saved', 'show my protocols', 'which modes do I have', 'what modes are there', 'my routines',
  ],
  'delete_protocol': [
    'delete gym mode', 'remove the sleeping routine', 'I dont want study mode anymore', 'erase that routine',
  ],
  'background_listening': [
    'always listen', 'hear me even when the screen is off', 'dont listen in background', 'keep hearing me',
    'stay awake', 'stop hearing me', 'listen when I am in other apps', 'listen all the time',
    'you can stop listening now', 'turn off background listening', 'ఎప్పుడూ వింటూ ఉండు',
  ],
  'find_contact': [
    'do you have Raviʼs phone number', 'is there a Suresh in my phone', 'what is moms number',
    'Ravi ka phone number do', 'whats the number of the plumber', 'Suresh number', 'give me dads number',
    'amma number cheppu',
  ],
  'set_my_names': [
    'people call me KG', 'I am Koushik', 'I go by KG', 'people know me as Koushik', 'my friends call me kittu',
    'remember my name is Koushik', 'call me boss',
  ],
  'forget_messages': [
    'wipe my messages', 'clear all the chats you read', 'delete the saved messages',
    'delete what you read from my chats', 'remove all saved whatsapp messages',
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = Store.instance;
  late ScriptedBrain ai;
  late Brain karen;

  setUp(() {
    ai = ScriptedBrain();
    karen = ai.brain();
    store
      ..brain = 'groq'
      ..planner = Planner()
      ..triage = TriageState()
      ..chats = ChatStore();
    store.protocols.clear();
    PlannerTools.triageBrain = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('karen/share'), (call) async => switch (call.method) {
              'notificationStatus' => 'running',
              'activeNotifications' => [
                  {'packageName': 'com.whatsapp', 'title': 'Arjun', 'content': 'lab at 5', 'onGoing': false, 'postTime': 1}
                ],
              _ => null,
            });
  });
  tearDown(() {
    store.chats = ChatStore();
    store.protocols.clear();
  });

  List<String> names(Sent s) => [for (final t in s.body['tools'] as List? ?? []) '${t['function']['name']}'];

  /// The size of a request as Karen counts it.
  int tokens(Sent s) => jsonEncode(s.messages).length ~/ 3 + jsonEncode(s.body['tools']).length ~/ 4;

  /// The first request for [text], asked in a Chat of its own.
  Future<Sent> askedFresh(String text) async {
    store.chats = ChatStore();
    ai.sent.clear();
    ai.script.clear();
    await say(karen, text);
    return ai.sent.first;
  }

  group('every tool', () {
    test('is in one group, and only one', () {
      final all = [for (final t in phoneTools) '${t['function']['name']}'];
      for (final name in all) {
        expect([for (final g in ToolGroup.values) if (g.tools.contains(name)) g.name], hasLength(1),
            reason: '"$name" must be in one group in lib/tool_groups.dart, or the Brain never gets it');
      }
      expect({for (final g in ToolGroup.values) ...g.tools}, all.toSet(), reason: 'a group names a tool that is gone');
    });

    for (final tool in phoneTools) {
      final name = '${tool['function']['name']}';
      test('is reached by what people say: $name', () async {
        expect(typical[name], isNotNull, reason: 'add typical sentences for "$name" to this test');
        final missed = [for (final text in [...typical[name]!, ...?alsoSaid[name]]) if (!names(await askedFresh(text)).contains(name)) text];
        expect(missed, isEmpty);
      });
    }
  });

  group('an ordinary question', () {
    const limit = 2000; // about 4,700 when every tool was sent
    const ordinary = [
      'what is photosynthesis', 'who is the prime minister of Japan', 'tell me a joke', 'how is the weather', 'call Amma',
      'set an alarm for 6', 'send hi to Nandan', 'open Instagram', 'read my notifications', 'anything for me?',
      "what's due this week", 'turn on the torch', 'I have a DBMS exam on Friday', 'what did I ask before', 'good morning',
      'stay on screen', 'read this bill', 'watch the CSE-B class group', 'explain normalisation with an example',
      'కిరణజన్య సంయోగక్రియ అంటే ఏమిటి', 'అమ్మకు కాల్ చెయ్', 'भारत की राजधानी क्या है', 'aaj mausam kaisa hai', 'thanks',
    ];
    test('is about $limit tokens or fewer', () async {
      final sizes = {for (final text in ordinary) text: tokens(await askedFresh(text))};
      expect({for (final e in sizes.entries) if (e.value > limit) e.key: e.value}, isEmpty);
    });

    test('still is when the user has things remembered and Protocols saved', () async {
      final before = [...store.memories];
      addTearDown(() => store.memories
        ..clear()
        ..addAll(before));
      for (final fact in ["The user's name is Koushik.", "The user's sister is Kavya.", 'The user studies CSE.']) {
        store.remember(fact);
      }
      store.saveProtocol('study mode', ['set volume to 20', 'open Spotify']);
      expect(tokens(await askedFresh('what is photosynthesis')), lessThanOrEqualTo(limit));
    });

    test('stays small in a long Chat', () async {
      for (var i = 0; i < 12; i++) {
        ai.script.add(Say('This is a long answer about the topic. ' * 20));
        await say(karen, 'question number $i about databases');
      }
      await say(karen, 'what is photosynthesis');
      expect(tokens(ai.sent.last), lessThanOrEqualTo(limit + 900));
    });
  });

  test('Diagnostics says how big the question was when a Brain was busy, but not what was asked', () async {
    ai.script.addAll([const Say.error(429), const Say('Okay.')]);
    await say(karen, 'send hi to Nandan');
    expect(Diag.lastError, matches(r'Groq .*busy \(429\), about 1\d\d\d tokens with core, people tools'));
    expect(Diag.lastError, isNot(contains('Nandan')));
  });

  test('the part that never changes comes first, the same with every question', () async {
    final a = await askedFresh('what is photosynthesis');
    final b = await askedFresh('call Amma');
    expect(b.system, a.system);
    expect(a.system, isNot(contains('date and time')));
    final core = names(a);
    expect(names(b).take(core.length), core, reason: 'what is added comes after');
    expect(jsonEncode((b.body['tools'] as List).take(core.length).toList()), jsonEncode(a.body['tools']));
    expect(a.raw, contains('Current local date and time'));
  });

  test('a Brain that takes only one set of instructions gets one', () async {
    store.brain = 'openrouter_free';
    addTearDown(() => store.brain = 'groq');
    final s = await askedFresh('what is photosynthesis');
    expect([for (final m in s.messages) m['role']], ['system', 'user']);
    expect(s.system, contains('Current local date and time'));
  });

  group('when the needed tools were not sent', () {
    test('the Brain asks for the group and goes on in the same turn', () async {
      ai.script.addAll([
        Say.tool('more_tools', {'groups': ['notifications', 'planner']}),
        Say.tool('read_notifications'),
        const Say('Arjun wrote: lab at 5.'),
      ]);
      final events = await karen.ask('what is the latest from Arjun').toList();
      expect(names(ai.sent[0]), isNot(contains('read_notifications')));
      expect(names(ai.sent[1]), containsAll(['read_notifications', 'offers_waiting']));
      expect('${ai.sent[1].messages.last['content']}', contains('read_notifications'));
      expect(events.whereType<TextDelta>().map((e) => e.text).join(), 'Arjun wrote: lab at 5.');
      expect(events.whereType<ToolStarted>().map((e) => e.name), ['read_notifications'], reason: 'asking for tools is not a step');
      expect(events.whereType<StepDone>(), hasLength(1));
    });

    test('every group can be asked for, and the Brain is told what is in it', () async {
      final sent = await askedFresh('what is photosynthesis');
      final ask = (sent.body['tools'] as List).firstWhere((t) => t['function']['name'] == 'more_tools')['function'];
      for (final g in ToolGroup.values.where((g) => g != ToolGroup.core)) {
        expect(ask['parameters']['properties']['groups']['items']['enum'], contains(g.name));
        expect(ask['description'], contains(g.about));
        if (g == ToolGroup.laptop) continue;
        store.chats = ChatStore();
        ai.sent.clear();
        ai.script.addAll([Say.tool('more_tools', {'groups': [g.name]}), const Say('Here.')]);
        await say(karen, 'what is photosynthesis');
        expect(names(ai.sent.last), containsAll(g.tools));
      }
    });

    test('asking for tools does not count as having done something', () async {
      ai.script.addAll([
        Say.tool('more_tools', {'groups': ['apps']}),
        const Say('Done, I opened it.'),
        const Say("I haven't opened it."),
      ]);
      expect(await say(karen, 'set it up for me'), "I haven't opened it.");
    });

    test('a tool the Brain calls by name without having it is sent to the next Brain', () async {
      ai.script.addAll([
        const Say.error(400,
            message: "tool call validation failed: attempted to call tool 'read_notifications' which was not in "
                'request.tools (tool_use_failed)',
            headers: {}),
        const Say('Okay.'),
      ]);
      await say(karen, 'what is the latest from Arjun');
      expect(names(ai.sent[0]), isNot(contains('read_notifications')));
      expect(names(ai.sent[1]), contains('read_notifications'));
    });

    test('a tool that another tool points to comes with its result', () async {
      ai.script.addAll([
        Say.tool('add_deadline', {'title': 'DBMS exam', 'kind': 'exam', 'due': '2099-12-20T09:30'}),
        const Say('Saved. Shall I add reminders?'),
      ]);
      await say(karen, 'what about the DBMS finals on the 20th');
      expect(names(ai.sent[1]), contains('answer_offer'));
    });
  });

  test('a request nothing points to gets every tool', () async {
    for (final text in ['Nandan ki aa vishayam', 'do the usual thing for Arjun', 'అర్జున్ సంగతి చూసుకో']) {
      expect(names(await askedFresh(text)), containsAll([for (final t in phoneTools) t['function']['name']]), reason: text);
    }
  });

  group('the last turns count too:', () {
    test('a yes to what Karen offered', () async {
      ai.script.add(const Say('Your exam is at 9. Shall I set an alarm for 7?'));
      await say(karen, 'what time should I get up');
      await say(karen, 'yes please');
      expect(names(ai.sent.last), contains('set_alarm'));
    });

    test('a correction, two turns later', () async {
      await say(karen, 'set an alarm for 6');
      await say(karen, 'make it 7');
      await say(karen, 'the second one');
      expect(names(ai.sent.last), contains('set_alarm'));
    });

    test('what the Brain used, when the words did not say so', () async {
      ai.script.addAll([
        Say.tool('more_tools', {'groups': ['phone']}), //
        Say.tool('battery_status'), const Say('It is at 20 percent.'),
      ]);
      await say(karen, 'how long will it last');
      await say(karen, 'and again');
      expect(names(ai.sent.last), contains('battery_status'));
    });

    test('the words for a message Karen asked for, whatever they are', () async {
      final realContacts = Tools.contacts;
      addTearDown(() => Tools.contacts = realContacts);
      Tools.contacts = ({ask = true}) async => [SavedContact('Arjun', const [SavedNumber('9000000001')])];
      ai.script.addAll([Say.tool('whatsapp_message', {'number': 'Arjun'}), const Say('Tell me the words.')]);
      await say(karen, 'message Arjun');
      await say(karen, 'why is the mango sweet');
      expect(names(ai.sent.last), contains('whatsapp_message'));
    });

    test('but a new Chat starts fresh', () async {
      await say(karen, 'set an alarm for 6');
      await store.chats.startNew();
      await say(karen, 'yes');
      expect(names(ai.sent.last), isNot(contains('set_alarm')));
    });
  });

  group('a Protocol gets the tools for all its steps', () {
    setUp(() => store.saveProtocol('home time', [
          'turn on the torch', 'WhatsApp Amma I am on my way', 'what is due tomorrow', 'open Spotify', //
        ]));
    const needed = ['flashlight', 'whatsapp_message', 'whats_due', 'open_phone_app'];

    test('when the user says its name', () async {
      await say(karen, 'home time');
      expect(names(ai.sent.first), containsAll(needed));
    });

    test('when the Brain starts it', () async {
      ai.script.addAll([Say.tool('run_protocol', {'name': 'home time'}), const Say('Done.')]);
      await say(karen, 'what comes when somebody is heading home');
      expect(names(ai.sent.first), isNot(contains('flashlight')));
      expect(names(ai.sent.last), containsAll(needed));
    });

    test('also when a step is in words Karen does not know', () async {
      store.saveProtocol('exam time', ['dhyanam modalu cheyinchu']);
      await say(karen, 'exam time');
      expect(names(ai.sent.first), containsAll([for (final t in phoneTools) t['function']['name']]));
    });
  });

  group('the laptop:', () {
    Future<HttpServer> laptop() async {
      final overrides = HttpOverrides.current; // tests get no network unless this is taken away
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) => request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'tools': [
            {'type': 'function', 'function': {'name': 'run_command', 'description': '[on the PC] Run it.', 'parameters': {}}}
          ]
        }))
        ..close());
      addTearDown(() async {
        await server.close(force: true);
        HttpOverrides.global = overrides;
      });
      karen.cfg
        ..pairToken = 't'
        ..lanUrl = 'http://127.0.0.1:${server.port}';
      return server;
    }

    test('its tools come when it is named, in any script, or in a Protocol', () async {
      await laptop();
      for (final text in ['how much space is left on my laptop', 'నా ల్యాప్‌టాప్ లో స్పేస్ ఎంత', 'लैपटॉप बंद करो']) {
        expect(names(await askedFresh(text)), contains('run_command'), reason: text);
      }
      expect(names(await askedFresh('what is photosynthesis')), isNot(contains('run_command')));
      store.saveProtocol('work time', ['start the backup on my laptop']);
      expect(names(await askedFresh('work time')), contains('run_command'));
    });

    test('the Brain can ask for it', () async {
      await laptop();
      ai.script.addAll([Say.tool('more_tools', {'groups': ['laptop']}), const Say('Okay.')]);
      await say(karen, 'how much disk space is left');
      expect(names(ai.sent.first), isNot(contains('run_command')));
      expect(names(ai.sent.last), contains('run_command'));
      expect('${ai.sent.last.messages.last['content']}', contains('run_command'));
    });

    test('and is told when it is not set up', () async {
      ai.script.addAll([Say.tool('more_tools', {'groups': ['laptop']}), const Say('Okay.')]);
      await say(karen, 'how much disk space is left');
      expect('${ai.sent.last.messages.last['content']}', contains('not set up'));
    });
  });

  test('a question from her icon still gets the tool for the screen', () async {
    await karen.ask('explain this', screen: Future.value(const ScreenText('a page'))).drain<void>();
    expect(names(ai.sent.first), contains('screen_question'));
  });
}
