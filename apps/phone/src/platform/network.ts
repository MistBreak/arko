import { network } from "@arko/phone-native";

export const addOnlineAgainListener = (listener: () => void) => network.addOnlineAgainListener(listener);
