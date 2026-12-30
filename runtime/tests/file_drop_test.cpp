#include "rivet/file_drop.hpp"

#include <cassert>
#include <cstddef>
#include <string>
#include <vector>

namespace {

using rivet::DropInbox;

bool same(std::vector<std::string> const& left,
          std::vector<std::string> const& right) {
  return left == right;
}

}  // namespace

int main() {
  // Records and drains in arrival order.
  DropInbox inbox;
  inbox.push("/tmp/a.txt");
  inbox.push("/tmp/b.txt");
  inbox.push_all({"/tmp/c.txt", "/tmp/d.txt"});
  assert(inbox.pending_count() == 4);
  assert(same(inbox.take(),
              std::vector<std::string>{"/tmp/a.txt", "/tmp/b.txt",
                                        "/tmp/c.txt", "/tmp/d.txt"}));
  assert(inbox.pending_count() == 0);
  assert(inbox.take().empty());

  // Draining is explicit; a drained item does not come back.
  inbox.push("/tmp/e.txt");
  auto const drained = inbox.take();
  assert(drained.size() == 1 && drained[0] == "/tmp/e.txt");
  inbox.push("/tmp/f.txt");
  assert(same(inbox.take(), std::vector<std::string>{"/tmp/f.txt"}));

  // An empty or oversize path is rejected whole, never truncated: cutting
  // a UTF-8 path mid-character would corrupt it.
  inbox.push("");
  assert(inbox.pending_count() == 0 && inbox.rejected_count() == 1);
  inbox.push(std::string(DropInbox::kMaxItemBytes, 'a'));
  assert(inbox.pending_count() == 1 && inbox.rejected_count() == 1);
  // A multi-byte character is not a byte to cut on: kMaxItemBytes + 4
  // valid UTF-8 bytes (one 3-byte CJK character past the limit) is
  // rejected whole, not truncated to kMaxItemBytes.
  std::string oversize(DropInbox::kMaxItemBytes + 1, 'a');
  oversize += "\xe6\x96\x87";  // one CJK character, 3 bytes
  assert(oversize.size() == DropInbox::kMaxItemBytes + 4);
  inbox.push(oversize);
  assert(inbox.pending_count() == 1 && inbox.rejected_count() == 2);

  // At capacity the inbox drops the oldest item, not the newest drop.
  DropInbox bounded;
  for (std::size_t i = 0; i < DropInbox::kMaxPending; ++i) {
    bounded.push("/tmp/" + std::to_string(i) + ".txt");
  }
  bounded.push("/tmp/newest.txt");
  assert(bounded.pending_count() == DropInbox::kMaxPending);
  assert(bounded.dropped_count() == 1);
  auto const kept = bounded.take();
  assert(kept.size() == DropInbox::kMaxPending);
  assert(kept.front() == "/tmp/1.txt");
  assert(kept.back() == "/tmp/newest.txt");

  // Counts are per-inbox and monotonic across drains.
  assert(bounded.dropped_count() == 1 && bounded.rejected_count() == 0);
  bounded.push("");
  assert(bounded.rejected_count() == 1 && bounded.pending_count() == 0);
  return 0;
}
