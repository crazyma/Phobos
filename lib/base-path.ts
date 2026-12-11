/**
 * 本站掛在網域的子路徑下（https://abbc-space.tw/phobos），網域根目錄 `/` 屬於另一個專案。
 * 單一來源：`next.config.ts` 的 `basePath` 與 `lib/site.ts` 的 `siteUrl()` 都讀這裡，
 * 避免「路由前綴」與「對外絕對網址」兩邊對不起來。
 *
 * 此檔刻意不 import 任何東西——`next.config.ts` 會直接載入它。
 */
export const BASE_PATH = "/phobos";
