require "rails_helper"

RSpec.describe Giveaways::EmailNormalizer do
  it "makes one address out of the spellings of one mailbox, and touches nothing else" do
    {
      "John.Smith@Gmail.com" => "johnsmith@gmail.com",
      "johnsmith+steam@gmail.com" => "johnsmith@gmail.com",
      "j.o.h.n.smith+a+b@googlemail.com" => "johnsmith@gmail.com",
      " Olha@Example.com " => "olha@example.com",
      "olha+games@example.com" => "olha@example.com",
      "first.last@ukr.net" => "first.last@ukr.net",
      "first_last-1@ukr.net" => "first_last-1@ukr.net",
      "+tag@example.com" => "+tag@example.com",
      "a@b@example.com" => "a@b@example.com",
      "name@notgmail.com" => "name@notgmail.com",
      "" => nil, nil => nil, "nobody" => nil, "@example.com" => nil, "name@" => nil
    }.each { |email, expected| expect(described_class.call(email)).to eq(expected), email.inspect }
  end
end
