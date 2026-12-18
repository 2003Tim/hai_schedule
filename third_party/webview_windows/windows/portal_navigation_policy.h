#ifndef WEBVIEW_WINDOWS_PORTAL_NAVIGATION_POLICY_H_
#define WEBVIEW_WINDOWS_PORTAL_NAVIGATION_POLICY_H_

#include <cstddef>
#include <string>
#include <string_view>

namespace portal_navigation {

constexpr bool EqualIgnoringAsciiCase(std::wstring_view left,
                                      std::wstring_view right) {
  const auto lower = [](wchar_t c) {
    return c >= L'A' && c <= L'Z' ? c + (L'a' - L'A') : c;
  };
  if (left.size() != right.size()) return false;
  for (std::size_t i = 0; i < left.size(); ++i) {
    if (lower(left[i]) != lower(right[i])) return false;
  }
  return true;
}

struct ParsedUrl {
  std::wstring_view host;
  std::wstring_view port;
  std::wstring_view suffix;
};

// WebView2 supplies a canonical serialized URI. Reject anything other than
// an exact campus hostname, and never accept credentials in the authority.
constexpr ParsedUrl Parse(std::wstring_view url, std::wstring_view scheme) {
  if (!EqualIgnoringAsciiCase(url.substr(0, scheme.size()), scheme)) {
    return {};
  }
  url.remove_prefix(scheme.size());
  const auto suffix_start = url.find_first_of(L"/?#");
  const auto authority = url.substr(0, suffix_start);
  const auto port_start = authority.find(L':');
  const auto host = authority.substr(0, port_start);
  if (!EqualIgnoringAsciiCase(host, L"authserver.hainanu.edu.cn") &&
      !EqualIgnoringAsciiCase(host, L"ehall.hainanu.edu.cn") &&
      !EqualIgnoringAsciiCase(host, L"jxgl.hainanu.edu.cn")) {
    return {};
  }
  return {host,
          port_start == std::wstring_view::npos ? std::wstring_view()
                                                : authority.substr(port_start),
          suffix_start == std::wstring_view::npos ? std::wstring_view()
                                                  : url.substr(suffix_start)};
}

constexpr bool PermitsHttps(std::wstring_view url) {
  const auto parsed = Parse(url, L"https://");
  return !parsed.host.empty() &&
         (parsed.port.empty() || parsed.port == L":443");
}

inline std::wstring UpgradeHttp(std::wstring_view url) {
  const auto parsed = Parse(url, L"http://");
  if (parsed.host.empty() ||
      (!parsed.port.empty() && parsed.port != L":80")) {
    return {};
  }
  auto target = std::wstring(L"https://");
  target.append(parsed.host);
  target.append(parsed.suffix);
  return target;
}

}  // namespace portal_navigation

#endif  // WEBVIEW_WINDOWS_PORTAL_NAVIGATION_POLICY_H_
