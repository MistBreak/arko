import { Linking } from "react-native";

export { canUseSpeech, speech, type SpeechAccess, type SpeechEvent, type SpeechProblem } from "@arko/phone-native";

export const openAppSettings = () => Linking.openSettings();
