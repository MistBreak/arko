import Constants from "expo-constants";
import { pages } from "@arko/phone-native";
import { appVersionLabel } from "../lib/appVersionLabel";

export const appVersion = () => {
  const release = pages.appRelease();
  return release ? appVersionLabel(release, __DEV__) : `Arko ${Constants.expoConfig?.version ?? "1.0"}`;
};
