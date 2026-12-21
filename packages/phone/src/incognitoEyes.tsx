import { requireNativeViewManager, requireOptionalNativeModule } from "expo-modules-core";
import { createElement, type ComponentType } from "react";
import type { ViewProps } from "react-native";

export type IncognitoEyesProps = ViewProps & {
  closed: boolean;
  pointSize: number;
  weight?: "light" | "regular" | "medium";
  color?: string;
};

const eyesModule = requireOptionalNativeModule("ArkoPhoneIncognitoEyes");

let nativeView: ComponentType<IncognitoEyesProps> | undefined;
const view = () => (nativeView ??= requireNativeViewManager<IncognitoEyesProps>("ArkoPhoneIncognitoEyes"));

export const incognitoEyesAvailable = () => eyesModule !== null;

export function IncognitoEyes(props: IncognitoEyesProps) {
  if (!eyesModule) return null;
  return createElement(view(), props);
}
